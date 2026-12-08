import AlarmKit
import Foundation
import Observation
import SwiftUI

/// AlarmKit 스케줄링과 앱 로컬 알람 목록을 함께 관리한다.
@Observable
final class AlarmStore {
    enum StoreError: LocalizedError {
        case notAuthorized

        var errorDescription: String? {
            switch self {
            case .notAuthorized: "알람 권한이 없습니다. 설정에서 알람 권한을 허용해 주세요."
            }
        }
    }

    private(set) var items: [AlarmItem] = []
    private(set) var authorizationState: AlarmManager.AuthorizationState

    private let manager = AlarmManager.shared
    private let defaults: UserDefaults
    private let storageKey = "ringee.alarmItems"

    /// 저장된 알람 (AlarmKit 에 아직 남아 있는지와 상관없이)
    private var savedItems: [UUID: AlarmItem] = [:]
    /// AlarmKit 에 등록 중인 알람. 등록이 끝나기 전에 온 알람 목록에 없더라도 울린 것으로 보지 않는다.
    @ObservationIgnored private var registeringIDs: Set<UUID> = []
    @ObservationIgnored private var observationTasks: [Task<Void, Never>] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.authorizationState = manager.authorizationState
        loadSavedItems()
        if let alarms = try? manager.alarms {
            sync(with: alarms)
        } else {
            refreshItems()
        }
    }

    /// AlarmKit 의 알람 · 권한 변경을 구독하고, 빠진 알람을 다시 등록한다.
    func startObserving() {
        guard observationTasks.isEmpty else { return }
        observationTasks.append(Task { [weak self] in
            await self?.restoreMissingAlarms()
        })
        observationTasks.append(Task { [weak self] in
            guard let updates = self?.manager.alarmUpdates else { return }
            for await alarms in updates {
                self?.sync(with: alarms)
            }
        })
        observationTasks.append(Task { [weak self] in
            guard let updates = self?.manager.authorizationUpdates else { return }
            for await state in updates {
                self?.authorizationState = state
            }
        })
    }

    // MARK: - Actions

    /// 새 알람을 등록한다. `item.id` 는 새로 만든 값이어야 한다.
    func add(_ item: AlarmItem) async throws {
        try await register(item)
    }

    /// 기존 알람을 `updated` 의 설정으로 바꾼다.
    /// 새 ID 로 먼저 등록한 뒤 기존 알람을 취소하므로, 등록에 실패하면 기존 알람이 그대로 남는다.
    /// 꺼진 알람은 AlarmKit 에 등록하지 않고 같은 ID 로 값만 바꿔 저장한다 (꺼진 상태 유지).
    func update(_ item: AlarmItem, with updated: AlarmItem) async throws {
        guard item.isEnabled else {
            var disabled = AlarmItem(
                id: item.id,
                hour: updated.hour,
                minute: updated.minute,
                weekdays: updated.weekdays,
                excludesHolidays: updated.excludesHolidays,
                snoozeEnabled: updated.snoozeEnabled,
                snoozeMinutes: updated.snoozeMinutes,
                label: updated.label,
                sound: updated.sound,
                isEnabled: false,
                group: updated.group
            )
            if disabled.label.isEmpty { disabled.label = "알람" }
            savedItems[item.id] = disabled
            refreshItems()
            persist()
            return
        }
        var replacement = updated
        if replacement.id == item.id {
            replacement = AlarmItem(
                hour: updated.hour,
                minute: updated.minute,
                weekdays: updated.weekdays,
                excludesHolidays: updated.excludesHolidays,
                snoozeEnabled: updated.snoozeEnabled,
                snoozeMinutes: updated.snoozeMinutes,
                label: updated.label,
                sound: updated.sound,
                group: updated.group
            )
        }
        try await register(replacement)
        delete(item)
    }

    /// 알람을 켜거나 끈다. 끄면 AlarmKit 알람만 취소하고 목록에는 남기며, 켜면 같은 ID 로 다시 등록한다.
    func setEnabled(_ item: AlarmItem, _ enabled: Bool) async throws {
        guard var stored = savedItems[item.id], stored.isEnabled != enabled else { return }
        stored.isEnabled = enabled
        if enabled {
            try await register(stored)
        } else {
            try? manager.cancel(id: stored.id)
            savedItems[stored.id] = stored
            refreshItems()
            persist()
        }
    }

    /// 사용자가 명시적으로 삭제할 때만 알람을 목록 · AlarmKit 에서 지운다.
    func delete(_ item: AlarmItem) {
        try? manager.cancel(id: item.id)
        savedItems[item.id] = nil
        refreshItems()
        persist()
    }

    // MARK: - Private

    /// 저장돼 있지만 AlarmKit 에 없는 알람(예: 예전 버전의 한 번만 울리는 알람이 울리고 사라진 경우)을 다시 등록한다.
    /// 사용자가 꺼 둔 알람과 "반복 안 함" 알람은 등록하지 않는다 (울린 "반복 안 함" 알람은 `sync` 에서 꺼진다).
    private func restoreMissingAlarms() async {
        guard manager.authorizationState == .authorized else { return }
        let liveIDs = Set(((try? manager.alarms) ?? []).map(\.id))
        for item in savedItems.values where item.isEnabled && !item.isOneTime && !liveIDs.contains(item.id) {
            _ = try? await AlarmManager.shared.schedule(id: item.id, configuration: Self.configuration(for: item))
        }
    }

    /// AlarmKit 에 등록하고 로컬 목록에 저장한다. 반복 요일이 있으면 매주 반복, "반복 안 함" 이면 다음에 오는 그 시각에 한 번.
    /// 등록에 실패하면 저장소를 등록 전 상태로 되돌린다 (꺼 둔 알람을 켜다 실패하면 꺼진 상태로 남는다).
    private func register(_ item: AlarmItem) async throws {
        try await ensureAuthorized()

        var item = item
        if item.label.isEmpty { item.label = "알람" }

        let previous = savedItems[item.id]
        savedItems[item.id] = item
        persist()
        registeringIDs.insert(item.id)
        defer { registeringIDs.remove(item.id) }
        do {
            _ = try await AlarmManager.shared.schedule(id: item.id, configuration: Self.configuration(for: item))
            refreshItems()
        } catch {
            savedItems[item.id] = previous
            persist()
            throw error
        }
    }

    /// 알람 하나에 해당하는 AlarmKit 설정.
    /// "반복 안 함" 일반 알람은 다음에 오는 그 시각에 한 번만 울리고(울린 뒤 AlarmKit 에서 사라진다),
    /// 그 외에는 반복 요일(없으면 7일 모두)로 매주 반복해 울린 뒤에도 남는다.
    /// TODO: 공휴일 제외(`excludesHolidays`)는 공휴일 데이터 출처가 정해지면 반영한다. (#4)
    private nonisolated static func configuration(for item: AlarmItem) -> AlarmManager.AlarmConfiguration<RingeeAlarmMetadata> {
        let schedule: Alarm.Schedule = item.isOneTime
            ? .fixed(item.nextOccurrence(after: .now))
            : .relative(.init(
                time: .init(hour: item.hour, minute: item.minute),
                repeats: .weekly(AlarmWeekday.effectiveDays(for: item.weekdays).map(\.localeWeekday))
            ))
        let alert = makeAlert(title: item.label, snoozeEnabled: item.snoozeEnabled)
        let presentation = AlarmPresentation(
            alert: alert,
            countdown: item.snoozeEnabled ? AlarmPresentation.Countdown(title: "다시 알림") : nil
        )
        let attributes = AlarmAttributes<RingeeAlarmMetadata>(
            presentation: presentation,
            tintColor: .orange
        )
        return AlarmManager.AlarmConfiguration(
            countdownDuration: item.snoozeEnabled
                ? Alarm.CountdownDuration(preAlert: nil, postAlert: TimeInterval(item.snoozeMinutes * 60))
                : nil,
            schedule: schedule,
            attributes: attributes,
            sound: item.sound.alertSound
        )
    }

    private func ensureAuthorized() async throws {
        switch manager.authorizationState {
        case .authorized:
            authorizationState = .authorized
        case .notDetermined:
            let state = try await AlarmManager.shared.requestAuthorization()
            authorizationState = state
            guard state == .authorized else { throw StoreError.notAuthorized }
        case .denied:
            authorizationState = .denied
            throw StoreError.notAuthorized
        @unknown default:
            throw StoreError.notAuthorized
        }
    }

    /// 다시 알림이 켜져 있으면 "다시 알림" 버튼을 누를 때 `postAlert` 만큼 카운트다운 뒤 다시 울린다.
    private nonisolated static func makeAlert(title: String, snoozeEnabled: Bool) -> AlarmPresentation.Alert {
        let resource = LocalizedStringResource(stringLiteral: title)
        let snoozeButton = snoozeEnabled
            ? AlarmButton(text: "다시 알림", textColor: .white, systemImageName: "repeat")
            : nil
        let behavior: AlarmPresentation.Alert.SecondaryButtonBehavior? = snoozeEnabled ? .countdown : nil
        if #available(iOS 26.1, *) {
            return AlarmPresentation.Alert(
                title: resource,
                secondaryButton: snoozeButton,
                secondaryButtonBehavior: behavior
            )
        } else {
            return AlarmPresentation.Alert(
                title: resource,
                stopButton: AlarmButton(text: "끄기", textColor: .white, systemImageName: "stop.circle"),
                secondaryButton: snoozeButton,
                secondaryButtonBehavior: behavior
            )
        }
    }

    /// AlarmKit 알람 목록이 바뀌어도 저장된 알람은 지우지 않는다.
    /// 울린 알람도 사용자가 삭제하기 전까지 목록에 남는다.
    /// 켜져 있던 "반복 안 함" 알람이 AlarmKit 에서 사라졌으면 울린 것으로 보고 꺼진 상태로 바꾼다.
    private func sync(with alarms: [Alarm]) {
        if manager.authorizationState == .authorized {
            let fired = Self.firedOneTimeIDs(
                in: savedItems.values,
                liveIDs: Set(alarms.map(\.id)).union(registeringIDs)
            )
            for id in fired {
                savedItems[id]?.isEnabled = false
            }
            if !fired.isEmpty { persist() }
        }
        refreshItems()
    }

    /// 켜져 있지만 AlarmKit 에 없는 "반복 안 함" 알람(= 이미 울린 알람)의 ID.
    /// `liveIDs` 에는 AlarmKit 에 남아 있거나 등록 중인 알람 ID 를 넘긴다.
    nonisolated static func firedOneTimeIDs(in items: some Sequence<AlarmItem>, liveIDs: Set<UUID>) -> Set<UUID> {
        Set(items.filter { $0.isEnabled && $0.isOneTime && !liveIDs.contains($0.id) }.map(\.id))
    }

    private func refreshItems() {
        items = savedItems.values.sorted {
            ($0.minuteOfDay, $0.label) < ($1.minuteOfDay, $1.label)
        }
    }

    private func loadSavedItems() {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([AlarmItem].self, from: data)
        else { return }
        savedItems = Dictionary(uniqueKeysWithValues: decoded.map { ($0.id, $0) })
    }

    private func persist() {
        let data = try? JSONEncoder().encode(Array(savedItems.values))
        defaults.set(data, forKey: storageKey)
    }
}
