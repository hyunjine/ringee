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
    /// 아직 울리지 않은 빠른 알람 (울릴 순서, #67). `items` 와 따로 저장하고, 울리거나 끄면 지운다.
    private(set) var quickAlarms: [QuickAlarm] = []
    /// 저장된 빠른 알람 사운드 설정 (#73). 쓸 때는 파일이 있는지 확인하는 `quickAlarmSound` 로 읽는다.
    private var savedQuickAlarmSound: AlarmSound = .systemDefault
    private(set) var authorizationState: AlarmManager.AuthorizationState
    /// 출근 그룹(사무실 · 재택)의 요일. nil 이면 아직 정하지 않았고, 첫 출근 알람의 요일로 정한다.
    private(set) var commuteSchedule: CommuteSchedule?

    private let manager = AlarmManager.shared
    private let defaults: UserDefaults
    private let storageKey = "ringee.alarmItems"
    private let commuteScheduleKey = "ringee.commuteSchedule"
    private let quickAlarmsKey = "ringee.quickAlarms"
    private let quickAlarmSoundKey = "ringee.quickAlarmSound"

    /// 저장된 알람 (AlarmKit 에 아직 남아 있는지와 상관없이)
    private var savedItems: [UUID: AlarmItem] = [:]
    /// AlarmKit 에 등록 중인 알람. 등록이 끝나기 전에 온 알람 목록에 없더라도 울린 것으로 보지 않는다.
    @ObservationIgnored private var registeringIDs: Set<UUID> = []
    /// 등록 중이거나, 등록했지만 아직 AlarmKit 알람 목록에서 본 적 없는 빠른 알람.
    /// 등록 전에 만들어진 목록이 늦게 도착해도 울린 것으로 보지 않는다.
    @ObservationIgnored private var unconfirmedQuickIDs: Set<UUID> = []
    @ObservationIgnored private var observationTasks: [Task<Void, Never>] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.authorizationState = manager.authorizationState
        #if DEBUG
        if Self.usesSampleData {
            loadSampleData()
            return
        }
        #endif
        loadSavedItems()
        loadCommuteSchedule()
        loadQuickAlarms()
        loadQuickAlarmSound()
        if let alarms = try? manager.alarms {
            sync(with: alarms)
        } else {
            removeFinishedQuickAlarms(states: nil)
            refreshItems()
        }
    }

    /// AlarmKit 의 알람 · 권한 변경을 구독하고, 빠진 알람을 다시 등록한다.
    func startObserving() {
        #if DEBUG
        // 샘플 데이터는 화면 확인용이라 AlarmKit 에 등록하지 않는다.
        if Self.usesSampleData { return }
        #endif
        guard observationTasks.isEmpty else { return }
        observationTasks.append(Task { [weak self] in
            // 예전 데이터에서 정한 출근 요일을 알람에 반영한 뒤, 빠진 알람을 다시 등록한다.
            try? await self?.applyCommuteSchedule()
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

    // MARK: - Commute schedule

    /// 출근 하위 그룹(사무실 · 재택)의 요일. 정하지 않았거나 일반 그룹이면 빈 집합이다.
    func commuteWeekdays(for group: AlarmGroup) -> Set<AlarmWeekday> {
        commuteSchedule?.weekdays(for: group) ?? []
    }

    /// 출근 하위 그룹의 요일을 바꾼다. 토 · 일은 버리고, 다른 하위 그룹은 월–금 − `days` 가 된다.
    /// 출근 알람의 요일을 모두 새 요일로 바꿔 켜진 알람을 AlarmKit 에 다시 등록하고,
    /// 요일이 없는 하위 그룹의 알람은 AlarmKit 에서만 취소한다 (목록 · 켜짐 상태는 유지).
    /// 일부 알람을 다시 등록하지 못해도 나머지는 계속 반영하고, 첫 오류를 던진다.
    func setCommuteWeekdays(_ days: Set<AlarmWeekday>, for group: AlarmGroup) async throws {
        guard group.isCommute else { return }
        commuteSchedule = (commuteSchedule ?? .unset).setting(days, for: group)
        persistCommuteSchedule()
        try await applyCommuteSchedule()
    }

    /// 알람이 실제로 울리는지. 꺼져 있거나, 요일이 없는 출근 하위 그룹의 알람이면 울리지 않는다.
    func rings(_ item: AlarmItem) -> Bool {
        item.isEnabled && !isSilenced(item)
    }

    // MARK: - Actions

    /// 새 알람을 등록한다. `item.id` 는 새로 만든 값이어야 한다.
    /// 출근 알람은 하위 그룹의 요일을 따른다. 출근 요일을 아직 정하지 않았으면 이 알람의 월–금 요일로 정한다.
    func add(_ item: AlarmItem) async throws {
        if item.group.isCommute, commuteSchedule == nil {
            commuteSchedule = CommuteSchedule.unset.setting(item.weekdays, for: item.group)
            persistCommuteSchedule()
        }
        try await register(applyingCommuteWeekdays(to: item))
    }

    /// 기존 알람을 `updated` 의 설정으로 바꾼다.
    /// 새 ID 로 먼저 등록한 뒤 기존 알람을 취소하므로, 등록에 실패하면 기존 알람이 그대로 남는다.
    /// 꺼진 알람은 AlarmKit 에 등록하지 않고 같은 ID 로 값만 바꿔 저장한다 (꺼진 상태 유지).
    func update(_ item: AlarmItem, with updated: AlarmItem) async throws {
        let updated = applyingCommuteWeekdays(to: updated)
        guard item.isEnabled else {
            var disabled = AlarmItem(
                id: item.id,
                hour: updated.hour,
                minute: updated.minute,
                weekdays: updated.weekdays,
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

    /// `sound` 를 쓰는 알람을 모두 `replacement` 로 바꾼다 (내 사운드를 지울 때, #52).
    /// ID 는 그대로 두고, 울리는 알람은 같은 ID 로 AlarmKit 에 다시 등록한다.
    /// 빠른 알람 설정과 등록된 빠른 알람도 함께 바꾼다 (#73).
    func replaceSound(_ sound: AlarmSound, with replacement: AlarmSound) async {
        await replaceQuickAlarmSound(sound, with: replacement)
        let affected = savedItems.values.filter { $0.sound == sound }
        guard !affected.isEmpty else { return }
        for var item in affected {
            item.sound = replacement
            savedItems[item.id] = item
        }
        refreshItems()
        persist()
        #if DEBUG
        if Self.usesSampleData { return }
        #endif
        guard manager.authorizationState == .authorized else { return }
        let liveIDs = Set(((try? manager.alarms) ?? []).map(\.id))
        for item in affected where liveIDs.contains(item.id) {
            guard let updated = savedItems[item.id] else { continue }
            try? manager.cancel(id: updated.id)
            registeringIDs.insert(updated.id)
            _ = try? await AlarmManager.shared.schedule(id: updated.id, configuration: Self.configuration(for: updated))
            registeringIDs.remove(updated.id)
        }
    }

    // MARK: - Quick alarms (#67)

    /// `date` (버튼을 누른 순간) 에서 정확히 `minutes` 분 뒤 한 번 울리는 알람을 등록한다.
    /// AlarmKit 등록에 실패하면 목록에 넣지 않고 에러를 던진다.
    @discardableResult
    func addQuickAlarm(minutes: Int, at date: Date = .now) async throws -> QuickAlarm {
        let alarm = QuickAlarm(minutes: minutes, after: date, sound: quickAlarmSound)
        #if DEBUG
        if Self.usesSampleData {
            quickAlarms = QuickAlarm.sorted(quickAlarms + [alarm])
            return alarm
        }
        #endif
        try await ensureAuthorized()
        unconfirmedQuickIDs.insert(alarm.id)
        do {
            _ = try await AlarmManager.shared.schedule(id: alarm.id, configuration: Self.configuration(for: alarm))
        } catch {
            unconfirmedQuickIDs.remove(alarm.id)
            throw error
        }
        quickAlarms = QuickAlarm.sorted(quickAlarms + [alarm])
        persistQuickAlarms()
        return alarm
    }

    /// 빠른 알람을 AlarmKit 에서 취소하고 목록에서 지운다 (토글 끄기 · 밀어서 삭제).
    func deleteQuickAlarm(_ alarm: QuickAlarm) {
        #if DEBUG
        if Self.usesSampleData {
            quickAlarms.removeAll { $0.id == alarm.id }
            return
        }
        #endif
        try? manager.cancel(id: alarm.id)
        removeQuickAlarms([alarm.id])
    }

    // MARK: - Quick alarm sound (#73)

    /// 다음에 맞추는 빠른 알람부터 쓸 사운드. 고른 내 사운드의 파일이 없으면 기본 사운드다.
    var quickAlarmSound: AlarmSound { savedQuickAlarmSound.playable }

    /// 빠른 알람 사운드를 바꿔 저장한다. 이미 등록된 빠른 알람은 그대로 둔다.
    func setQuickAlarmSound(_ sound: AlarmSound) {
        savedQuickAlarmSound = sound
        #if DEBUG
        if Self.usesSampleData { return }
        #endif
        defaults.set(sound.storageValue, forKey: quickAlarmSoundKey)
    }

    private func loadQuickAlarmSound() {
        savedQuickAlarmSound = defaults.string(forKey: quickAlarmSoundKey).flatMap(AlarmSound.init(storageValue:)) ?? .systemDefault
    }

    /// 빠른 알람 설정과 등록된 빠른 알람에서 `sound` 를 `replacement` 로 바꾸고, 같은 시점으로 AlarmKit 에 다시 등록한다.
    /// 새 ID 로 먼저 등록한 뒤 기존 알람을 취소하므로, 등록에 실패해도 기존 알람은 그 시점에 울린다.
    /// 울릴 시점이 지났거나 울리는 중인 알람은 다시 등록하지 않는다.
    private func replaceQuickAlarmSound(_ sound: AlarmSound, with replacement: AlarmSound) async {
        if savedQuickAlarmSound == sound { setQuickAlarmSound(replacement) }
        let affected = quickAlarms.filter { $0.sound == sound }
        guard !affected.isEmpty else { return }
        for index in quickAlarms.indices where quickAlarms[index].sound == sound {
            quickAlarms[index].sound = replacement
        }
        #if DEBUG
        if Self.usesSampleData { return }
        #endif
        persistQuickAlarms()
        guard manager.authorizationState == .authorized else { return }
        for alarm in affected where canReschedule(alarm) {
            let updated = QuickAlarm(fireDate: alarm.fireDate, sound: replacement)
            unconfirmedQuickIDs.insert(updated.id)
            do {
                _ = try await AlarmManager.shared.schedule(id: updated.id, configuration: Self.configuration(for: updated))
            } catch {
                unconfirmedQuickIDs.remove(updated.id)
                continue
            }
            // 등록하는 동안 지웠거나 울리기 시작했으면 새로 등록한 쪽을 취소한다.
            guard canReschedule(alarm), let index = quickAlarms.firstIndex(where: { $0.id == alarm.id }) else {
                try? manager.cancel(id: updated.id)
                unconfirmedQuickIDs.remove(updated.id)
                continue
            }
            quickAlarms[index] = updated
            unconfirmedQuickIDs.remove(alarm.id)
            persistQuickAlarms()
            try? manager.cancel(id: alarm.id)
        }
    }

    /// 아직 울릴 시점 전이고 AlarmKit 에서 기다리는 중인지
    private func canReschedule(_ alarm: QuickAlarm) -> Bool {
        guard alarm.fireDate > .now, let alarms = try? manager.alarms else { return false }
        return alarms.contains { $0.id == alarm.id && $0.state == .scheduled }
    }

    // MARK: - Private

    /// 요일이 없는 출근 하위 그룹의 알람인지
    private func isSilenced(_ item: AlarmItem) -> Bool {
        item.group.isCommute && commuteWeekdays(for: item.group).isEmpty
    }

    /// 출근 알람이면 요일을 하위 그룹의 요일로 맞춘다. 요일이 없으면(울리지 않음) 알람의 요일을 그대로 둔다.
    private func applyingCommuteWeekdays(to item: AlarmItem) -> AlarmItem {
        let days = commuteWeekdays(for: item.group)
        guard item.group.isCommute, !days.isEmpty else { return item }
        var item = item
        item.weekdays = days
        return item
    }

    /// 출근 요일을 모든 출근 알람에 반영한다.
    /// - 요일이 없는 하위 그룹: AlarmKit 에서만 취소 (목록 · 켜짐 상태 유지)
    /// - 요일이 바뀐 알람: `update` 로 새 요일을 저장하고, 켜져 있으면 다시 등록
    /// - 요일은 같지만 켜져 있는데 AlarmKit 에 없는 알람(울리지 않던 그룹이 다시 요일을 받은 경우): 다시 등록
    private func applyCommuteSchedule() async throws {
        let liveIDs = Set(((try? manager.alarms) ?? []).map(\.id))
        var firstError: (any Error)?
        for item in savedItems.values where item.group.isCommute {
            let days = commuteWeekdays(for: item.group)
            do {
                if days.isEmpty {
                    if liveIDs.contains(item.id) { try? manager.cancel(id: item.id) }
                } else if item.weekdays != days {
                    var rescheduled = item
                    rescheduled.weekdays = days
                    try await update(item, with: rescheduled)
                } else if item.isEnabled, !liveIDs.contains(item.id) {
                    try await register(item)
                }
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        if let firstError { throw firstError }
    }

    /// 저장된 알람 ID 만 본다 (요리 타이머 실행은 다시 등록하지 않는다).
    /// 저장돼 있지만 AlarmKit 에 없는 알람(예: 예전 버전의 한 번만 울리는 알람이 울리고 사라진 경우)을 다시 등록한다.
    /// 사용자가 꺼 둔 알람 · 요일이 없는 출근 하위 그룹의 알람 · "반복 안 함" 알람은 등록하지 않는다
    /// (울린 "반복 안 함" 알람은 `sync` 에서 꺼진다).
    private func restoreMissingAlarms() async {
        guard manager.authorizationState == .authorized else { return }
        let liveIDs = Set(((try? manager.alarms) ?? []).map(\.id))
        for item in savedItems.values where rings(item) && !item.isOneTime && !liveIDs.contains(item.id) {
            _ = try? await AlarmManager.shared.schedule(id: item.id, configuration: Self.configuration(for: item))
        }
    }

    /// AlarmKit 에 등록하고 로컬 목록에 저장한다. 반복 요일이 있으면 매주 반복, "반복 안 함" 이면 다음에 오는 그 시각에 한 번.
    /// 등록에 실패하면 저장소를 등록 전 상태로 되돌린다 (꺼 둔 알람을 켜다 실패하면 꺼진 상태로 남는다).
    /// 요일이 없는 출근 하위 그룹의 알람은 AlarmKit 에 등록하지 않고 목록에만 저장한다.
    private func register(_ item: AlarmItem) async throws {
        var item = item
        if item.label.isEmpty { item.label = "알람" }

        if isSilenced(item) {
            try? manager.cancel(id: item.id)
            savedItems[item.id] = item
            refreshItems()
            persist()
            return
        }

        try await ensureAuthorized()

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
    private nonisolated static func configuration(for item: AlarmItem) -> AlarmManager.AlarmConfiguration<RingeeAlarmMetadata> {
        let schedule: Alarm.Schedule = item.isOneTime
            ? .fixed(item.nextOccurrence(after: .now))
            : .relative(.init(
                time: .init(hour: item.hour, minute: item.minute),
                repeats: .weekly(AlarmWeekday.effectiveDays(for: item.weekdays).map(\.localeWeekday))
            ))
        return configuration(
            schedule: schedule,
            title: item.label,
            snoozeMinutes: item.snoozeEnabled ? item.snoozeMinutes : nil,
            sound: item.sound
        )
    }

    /// 빠른 알람의 AlarmKit 설정. 초까지 포함한 시점에 등록할 때의 사운드로 한 번만 울리고, 다시 알림은 없다.
    private nonisolated static func configuration(for alarm: QuickAlarm) -> AlarmManager.AlarmConfiguration<RingeeAlarmMetadata> {
        configuration(schedule: .fixed(alarm.fireDate), title: QuickAlarm.title, snoozeMinutes: nil, sound: alarm.sound)
    }

    /// `snoozeMinutes` 가 nil 이면 다시 알림 없이 울린다.
    private nonisolated static func configuration(
        schedule: Alarm.Schedule,
        title: String,
        snoozeMinutes: Int?,
        sound: AlarmSound
    ) -> AlarmManager.AlarmConfiguration<RingeeAlarmMetadata> {
        let presentation = AlarmPresentation(
            alert: makeAlert(title: title, snoozeEnabled: snoozeMinutes != nil),
            countdown: snoozeMinutes == nil ? nil : AlarmPresentation.Countdown(title: "다시 알림")
        )
        let attributes = AlarmAttributes<RingeeAlarmMetadata>(
            presentation: presentation,
            tintColor: .orange
        )
        return AlarmManager.AlarmConfiguration(
            countdownDuration: snoozeMinutes.map {
                Alarm.CountdownDuration(preAlert: nil, postAlert: TimeInterval($0 * 60))
            },
            schedule: schedule,
            attributes: attributes,
            sound: sound.alertSound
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
    /// AlarmKit 목록에는 요리 타이머 실행(`CookingTimerStore.runs`)도 섞여 있으므로, 저장된 알람 ID 만 다룬다.
    /// 켜져 있던 "반복 안 함" 알람이 AlarmKit 에서 사라졌으면 울린 것으로 보고 꺼진 상태로 바꾼다.
    /// 빠른 알람만 예외로, 울리기 시작하면 목록에서 지운다.
    private func sync(with alarms: [Alarm]) {
        let isAuthorized = manager.authorizationState == .authorized
        removeFinishedQuickAlarms(
            states: isAuthorized ? Dictionary(alarms.map { ($0.id, $0.state) }) { $1 } : nil
        )
        if isAuthorized {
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

    /// 울리는 중이거나 이미 끝난 빠른 알람의 ID.
    /// - 울릴 시점이 지났으면 끝난 것이다 (앱이 꺼져 있는 동안 울린 경우 포함).
    /// - 울리는 중(`alerting`)이거나 AlarmKit 에서 사라졌으면 끝난 것이다.
    ///   단, `unconfirmedIDs` (등록 중이거나 등록 직후라 아직 목록에서 본 적 없는 알람) 는 없어도 끝난 것으로 보지 않는다.
    ///
    /// `states` 는 AlarmKit 의 알람 상태. 권한이 없어 믿을 수 없으면 nil 을 넘기고, 그때는 시점만 본다.
    nonisolated static func finishedQuickAlarmIDs(
        in alarms: some Sequence<QuickAlarm>,
        states: [UUID: Alarm.State]?,
        unconfirmedIDs: Set<UUID>,
        now: Date
    ) -> Set<UUID> {
        Set(alarms.filter { alarm in
            if alarm.fireDate <= now { return true }
            guard let states else { return false }
            guard let state = states[alarm.id] else { return !unconfirmedIDs.contains(alarm.id) }
            return state == .alerting
        }.map(\.id))
    }

    /// 울렸거나 끝난 빠른 알람을 목록에서만 지운다. AlarmKit 에서 취소하면 울리던 소리가 멈추므로 취소하지 않는다.
    private func removeFinishedQuickAlarms(states: [UUID: Alarm.State]?) {
        if let states { unconfirmedQuickIDs.subtract(states.keys) }
        let finished = Self.finishedQuickAlarmIDs(
            in: quickAlarms,
            states: states,
            unconfirmedIDs: unconfirmedQuickIDs,
            now: .now
        )
        if !finished.isEmpty { removeQuickAlarms(finished) }
    }

    private func removeQuickAlarms(_ ids: Set<UUID>) {
        quickAlarms.removeAll { ids.contains($0.id) }
        unconfirmedQuickIDs.subtract(ids)
        persistQuickAlarms()
    }

    private func loadQuickAlarms() {
        guard let data = defaults.data(forKey: quickAlarmsKey),
              let decoded = try? JSONDecoder().decode([QuickAlarm].self, from: data)
        else { return }
        quickAlarms = QuickAlarm.sorted(decoded)
    }

    private func persistQuickAlarms() {
        let data = try? JSONEncoder().encode(quickAlarms)
        defaults.set(data, forKey: quickAlarmsKey)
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

    /// 저장된 출근 요일을 읽는다. 없으면(#19 이전 데이터) 기존 출근 알람의 요일로 정해 저장한다.
    /// 알람의 요일 · AlarmKit 등록은 `startObserving` 에서 `applyCommuteSchedule` 로 맞춘다.
    private func loadCommuteSchedule() {
        if let data = defaults.data(forKey: commuteScheduleKey),
           let schedule = try? JSONDecoder().decode(CommuteSchedule.self, from: data) {
            commuteSchedule = schedule
            return
        }
        commuteSchedule = CommuteSchedule.migrated(from: Array(savedItems.values))
        persistCommuteSchedule()
    }

    private func persist() {
        #if DEBUG
        // 샘플 데이터가 저장된 알람을 덮어쓰지 않게 한다.
        if Self.usesSampleData { return }
        #endif
        let data = try? JSONEncoder().encode(Array(savedItems.values))
        defaults.set(data, forKey: storageKey)
    }

    private func persistCommuteSchedule() {
        if let commuteSchedule, let data = try? JSONEncoder().encode(commuteSchedule) {
            defaults.set(data, forKey: commuteScheduleKey)
        } else {
            defaults.removeObject(forKey: commuteScheduleKey)
        }
    }

    // MARK: - Sample data (DEBUG)

    #if DEBUG
    /// `-RingeeSampleAlarms` 실행 인자가 있으면 저장소 대신 디자인 확인용 샘플 알람을 보여 준다 (저장 · AlarmKit 등록 안 함).
    static var usesSampleData: Bool {
        ProcessInfo.processInfo.arguments.contains("-RingeeSampleAlarms")
    }

    private func loadSampleData() {
        let samples = [
            AlarmItem(hour: 7, minute: 0, label: "출발 준비", sound: .morning, group: .office),
            AlarmItem(hour: 7, minute: 0, label: "출발 준비", sound: .morning, group: .office),
            AlarmItem(hour: 8, minute: 0, label: "기상", sound: .systemDefault, group: .home),
            AlarmItem(hour: 7, minute: 0, weekdays: AlarmWeekday.weekdays, label: "기상", sound: .bell, group: .general),
            AlarmItem(hour: 13, minute: 30, weekdays: [], label: "점심 약속", sound: .chime, isEnabled: false, group: .general),
        ]
        savedItems = Dictionary(uniqueKeysWithValues: samples.map { ($0.id, $0) })
        commuteSchedule = CommuteSchedule(office: [.monday, .tuesday, .thursday])
        quickAlarms = [QuickAlarm(minutes: 10, after: .now)]
        refreshItems()
    }
    #endif
}
