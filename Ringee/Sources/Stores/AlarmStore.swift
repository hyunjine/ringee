import AlarmKit
import Foundation
import Observation
import SwiftUI

/// AlarmKit 스케줄링과 앱 로컬 알람 목록을 함께 관리한다.
@Observable
final class AlarmStore {
    enum StoreError: LocalizedError {
        case notAuthorized
        /// 취소하지 못해 AlarmKit 에 아직 등록되어 있다.
        case cancelFailed
        /// 울리는 중이거나 다시 알림을 기다리는 알람이 있어 쉬는 날을 아직 반영하지 못했다 (#82).
        case alarmActive

        var errorDescription: String? {
            switch self {
            case .notAuthorized: "알람 권한이 없습니다. 설정에서 알람 권한을 허용해 주세요."
            case .cancelFailed: "알람이 아직 등록되어 있어 울릴 수 있습니다. 목록에 남겨 두고 다시 시도합니다."
            case .alarmActive: "울리는 중이거나 다시 알림을 기다리는 알람이 있어 아직 반영하지 못했습니다."
            }
        }
    }

    /// 취소하지 못해 다시 시도할 일. 취소되면 목록에 반영한다.
    enum PendingCancellation: String, Codable {
        /// 목록에서 지운다.
        case delete
        /// 꺼진 채로 목록에 남긴다.
        case disable
    }

    /// 쉬는 날이 걸린 요일을 잇는 고정 알람 하나 (#82). `DayOffPlan` 참고.
    nonisolated struct BridgeAlarm: Codable, Hashable, Sendable {
        let id: UUID
        let fireDate: Date
        /// 그 요일의 마지막 다리 알람이라 "앱을 열어 주세요" 안내를 붙였는지
        let isLast: Bool
    }

    /// AlarmKit 에 등록할 내용. `schedule` · `weekdays` 는 `configuration` 에 들어 있는 일정과 같다.
    private struct Registration: Sendable {
        let schedule: RegisteredAlarm.Schedule
        var weekdays: Set<AlarmWeekday>?
        let configuration: @Sendable () -> AlarmManager.AlarmConfiguration<RingeeAlarmMetadata>
    }

    private(set) var items: [AlarmItem] = []
    /// 출근 알람이 울리지 않는 날 (#82). 오늘부터의 날짜만 남긴다.
    private(set) var daysOff: Set<CalendarDay> = []
    /// 요일마다 마지막 다리 알람이 울리는 시점. 이 뒤로는 앱이 열려야 그 요일 알람이 울린다.
    private(set) var bridgeWarningDates: [Date] = []
    /// 아직 끝나지 않은 빠른 알람 (울릴 순서, #67). `items` 와 따로 저장하고, 울림을 끝내거나 끄면 지운다.
    /// 울리는 중 · 다시 알림을 기다리는 중에도 남겨 취소할 수 있게 한다.
    private(set) var quickAlarms: [QuickAlarm] = []
    /// 빠른 알람의 AlarmKit 상태 (울리는 중 · 다시 알림 대기 중을 구분해 보여 준다)
    private(set) var quickAlarmStates: [UUID: Alarm.State] = [:]
    /// 저장된 빠른 알람 사운드 설정 (#73). 쓸 때는 파일이 있는지 확인하는 `quickAlarmSound` 로 읽는다.
    private var savedQuickAlarmSound: AlarmSound = .systemDefault
    private(set) var authorizationState: AlarmManager.AuthorizationState
    /// 출근 그룹(사무실 · 재택)의 요일. nil 이면 아직 정하지 않았고, 첫 출근 알람의 요일로 정한다.
    private(set) var commuteSchedule: CommuteSchedule?

    /// 화면에서 기다리지 않는 작업(앱을 켤 때의 등록 등) 중에 취소하지 못한 횟수. 늘어나면 목록 화면이 알린다.
    private(set) var backgroundCancelFailures = 0

    private let scheduler: any AlarmScheduling
    private let defaults: UserDefaults
    private let storageKey = "ringee.alarmItems"
    private let commuteScheduleKey = "ringee.commuteSchedule"
    private let quickAlarmsKey = "ringee.quickAlarms"
    private let quickAlarmSoundKey = "ringee.quickAlarmSound"
    private let pendingCancellationsKey = "ringee.pendingCancellations"
    private let daysOffKey = "ringee.daysOff"
    private let bridgesKey = "ringee.bridgeAlarms"
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let calendar: Calendar
    /// 알람 ID → 그 알람의 다리 알람. 등록 전에 먼저 넣고 저장해, 정리가 남은 알람으로 보지 않게 한다.
    @ObservationIgnored private var bridges: [UUID: [BridgeAlarm]] = [:]
    /// 매주 반복 요일을 이 값으로 다시 등록해 봤다. AlarmKit 이 다른 요일을 돌려줘도 같은 등록을 되풀이하지 않는다.
    @ObservationIgnored private var weeklyAttempts: [UUID: Set<AlarmWeekday>] = [:]
    /// 울리는 중이거나 다시 알림을 기다려서 매주 반복 요일을 아직 바꾸지 못한 알람. 끝나면 다시 맞춘다.
    @ObservationIgnored private var deferredIDs: Set<UUID> = []
    @ObservationIgnored private var reconcileTask: Task<(any Error)?, Never>?

    /// 저장된 알람 (AlarmKit 에 아직 남아 있는지와 상관없이)
    private var savedItems: [UUID: AlarmItem] = [:]
    /// ID 마다 가장 최근의 등록 요청. 등록을 기다리는 사이 삭제 · 끄기(`revokeRegistration`)나 새 요청이 오면 값이 달라지고,
    /// 그러면 등록이 끝나는 즉시 취소한다 (#72).
    @ObservationIgnored private var registrationTokens: [UUID: UUID] = [:]
    /// AlarmKit 의 응답을 기다리는 등록. 같은 ID 는 한 번에 하나씩만 등록한다.
    @ObservationIgnored private var registrationTasks: [UUID: Task<Bool, any Error>] = [:]
    /// 등록 중인 빠른 알람. 목록에는 아직 없지만, 등록 직후 앱이 꺼져도 남도록 저장은 먼저 한다.
    @ObservationIgnored private var registeringQuickAlarms: [UUID: QuickAlarm] = [:]
    /// 사운드를 바꾸려고 새 ID 로 등록 중인 빠른 알람. 목록의 기존 알람과 바꾸기 전까지 남은 알람으로 보지 않는다 (#73).
    @ObservationIgnored private var replacementQuickIDs: Set<UUID> = []
    /// `update` 가 새 ID 로 바꾸는 중인 알람 → 가장 최근의 새 ID. 그 사이 삭제하면 값이 없어진다.
    @ObservationIgnored private var replacements: [UUID: UUID] = [:]
    /// 취소하지 못해 다시 시도할 알람. 목록에는 켜진 채로 남아 있다.
    @ObservationIgnored private var pendingCancellations: [UUID: PendingCancellation] = [:]
    /// 울릴 시점 전에 AlarmKit 목록에서 사라져 지운 빠른 알람 · 꺼진 상태로 바꾼 "반복 안 함" 알람.
    /// AlarmKit 이 불완전한 목록을 준 것이었다면 다시 보일 때 되돌린다.
    @ObservationIgnored private var vanishedQuickAlarms: [UUID: QuickAlarm] = [:]
    @ObservationIgnored private var vanishedOneTimeIDs: Set<UUID> = []
    /// 이번 실행에서 이 저장소가 등록한 알람
    @ObservationIgnored private var sessionIDs: Set<UUID> = []
    /// 저장된 알람을 제대로 읽었는지. 읽지 못했으면 AlarmKit 의 모르는 알람이 남은 것인지 확신할 수 없다.
    @ObservationIgnored private var isStorageTrusted = false
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private let retryDelays: [Duration]
    /// 버튼(분)마다 마지막으로 받아들인 누른 시점
    @ObservationIgnored private var lastQuickTaps: [Int: Date] = [:]
    /// 등록 중이거나, 등록했지만 아직 AlarmKit 알람 목록에서 본 적 없는 빠른 알람.
    /// 등록 전에 만들어진 목록이 늦게 도착해도 울린 것으로 보지 않는다.
    @ObservationIgnored private var unconfirmedQuickIDs: Set<UUID> = []
    @ObservationIgnored private var observationTasks: [Task<Void, Never>] = []

    init(
        defaults: UserDefaults = .standard,
        scheduler: (any AlarmScheduling)? = nil,
        retryDelays: [Duration] = [.seconds(1), .seconds(5), .seconds(15), .seconds(60)],
        calendar: Calendar = .current,
        now: @escaping () -> Date = { .now }
    ) {
        let scheduler = scheduler ?? AlarmKitAlarmScheduler()
        self.now = now
        self.calendar = calendar
        self.defaults = defaults
        self.scheduler = scheduler
        self.retryDelays = retryDelays
        self.authorizationState = scheduler.authorizationState
        #if DEBUG
        if Self.usesSampleData {
            loadSampleData()
            return
        }
        #endif
        isStorageTrusted = Self.isTrusted(
            items: defaults.data(forKey: storageKey),
            quickAlarms: defaults.data(forKey: quickAlarmsKey)
        )
        loadSavedItems()
        loadCommuteSchedule()
        loadQuickAlarms()
        loadQuickAlarmSound()
        loadPendingCancellations()
        loadDaysOff()
        if let alarms = try? scheduler.registeredAlarms() {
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
        cancelUnwantedAlarms()
        observationTasks.append(Task { [weak self] in
            // 예전 데이터에서 정한 출근 요일을 알람에 반영한 뒤, 빠진 알람을 다시 등록한다.
            do { try await self?.applyCommuteSchedule() } catch { self?.reportBackgroundFailure(error) }
            await self?.reconcileRegistrations()
        })
        observationTasks.append(Task { [weak self] in
            guard let updates = self?.scheduler.alarmUpdates() else { return }
            for await alarms in updates {
                self?.sync(with: alarms)
                self?.cancelUnwantedAlarms()
                self?.resumeDeferredAlarms(in: alarms)
            }
        })
        observationTasks.append(Task { [weak self] in
            guard let updates = self?.scheduler.authorizationUpdates() else { return }
            for await state in updates {
                self?.authorizationState = state
            }
        })
    }

    /// 앱이 다시 앞으로 올 때 AlarmKit 과 맞추고, 취소하지 못한 알람 · 남은 알람을 다시 취소한다.
    func refresh() {
        guard !observationTasks.isEmpty, let alarms = try? scheduler.registeredAlarms() else { return }
        sync(with: alarms)
        cancelUnwantedAlarms()
        // 쉬는 날이 지났으면 그 요일을 매주 반복으로 되돌린다.
        Task { await reconcileRegistrations() }
    }

    // MARK: - 쉬는 날 (#82)

    /// 쉬는 날을 바꿔 저장하고 출근 알람 등록에 반영한다. 지난 날짜는 버린다.
    /// 반영하지 못한 알람이 있으면 저장은 그대로 두고 첫 오류를 던진다 (그 알람은 쉬는 날에도 울릴 수 있다).
    /// 울리는 중이거나 다시 알림을 기다리는 알람은 끊지 않고, `StoreError.alarmActive` 를 던진 뒤 끝나면 반영한다.
    func setDaysOff(_ days: Set<CalendarDay>) async throws {
        let today = CalendarDay(now(), calendar: calendar)
        daysOff = days.filter { $0 >= today }
        #if DEBUG
        if Self.usesSampleData { return }
        #endif
        persistDaysOff()
        if let error = await reconcileRegistrations() { throw error }
        if !deferredIDs.isEmpty { throw StoreError.alarmActive }
    }

    /// 울림이나 다시 알림이 끝난 알람의 미뤄 둔 등록을 맞춘다.
    private func resumeDeferredAlarms(in alarms: [RegisteredAlarm]) {
        let active = Set(alarms.filter { $0.state != .scheduled }.map(\.id))
        guard !deferredIDs.isSubset(of: active) else { return }
        deferredIDs.formIntersection(active)
        Task { await reconcileRegistrations() }
    }

    /// `item` 을 AlarmKit 에 어떻게 등록할지. 쉬는 날은 출근 알람에만 반영한다.
    private func plan(for item: AlarmItem) -> DayOffPlan {
        let weekdays = Set(AlarmWeekday.effectiveDays(for: item.weekdays))
        guard item.group.isCommute, !daysOff.isEmpty else { return .weekly(weekdays) }
        return .make(hour: item.hour, minute: item.minute, weekdays: weekdays, daysOff: daysOff, now: now(), calendar: calendar)
    }

    /// 등록된 상태가 `plan(for:)` 과 다른지 (빠진 알람 · 요일이 다른 매주 반복 · 빠지거나 남은 다리 알람).
    /// 울리는 중이거나 다시 알림을 기다리는 매주 반복 알람은 `schedule` 이 끝난 뒤로 미룬다.
    private func needsRegistration(_ item: AlarmItem) -> Bool {
        guard let alarms = try? scheduler.registeredAlarms() else { return false }
        let plan = plan(for: item)
        let registered = Dictionary(alarms.map { ($0.id, $0) }) { $1 }
        if let current = registered[item.id] {
            if current.state == .scheduled {
                if plan.weeklyDays.isEmpty { return true }
                if !weeklyMatches(current, item, plan), weeklyAttempts[item.id] != plan.weeklyDays { return true }
            } else if plan.weeklyDays.isEmpty || !weeklyMatches(current, item, plan) {
                return true // `schedule` 이 끝난 뒤에 맞추도록 미룬다.
            }
        } else if !plan.weeklyDays.isEmpty {
            return true
        }
        let existing = bridges[item.id] ?? []
        for date in plan.fixedDates {
            guard let bridge = existing.first(where: { $0.fireDate == date && $0.isLast == plan.lastDates.contains(date) }),
                  registered[bridge.id] != nil
            else { return true }
        }
        return existing.contains {
            !isActive($0, registered[$0.id])
                && (!plan.fixedDates.contains($0.fireDate) || $0.isLast != plan.lastDates.contains($0.fireDate))
        }
    }

    /// 다리 알람이 AlarmKit 에 남아 울리는 중이거나 다시 알림을 기다리는지 (울릴 시점이 막 된 경우 포함).
    private func isActive(_ bridge: BridgeAlarm, _ registered: RegisteredAlarm?) -> Bool {
        guard let registered else { return false }
        return registered.state != .scheduled || bridge.fireDate <= now()
    }

    /// 저장된 알람의 등록을 지금의 쉬는 날 · 시각에 맞춘다. 저장돼 있지만 AlarmKit 에 없는 알람도 다시 등록한다.
    /// 사용자가 꺼 둔 알람 · 요일이 없는 출근 하위 그룹의 알람 · "반복 안 함" 알람은 등록하지 않는다
    /// (울린 "반복 안 함" 알람은 `sync` 에서 꺼진다). 한 번에 하나씩만 돈다.
    /// - Returns: 맞추지 못한 알람이 있으면 첫 오류
    @discardableResult
    private func reconcileRegistrations() async -> (any Error)? {
        let previous = reconcileTask
        let task = Task { [self] () -> (any Error)? in
            _ = await previous?.value
            return await runReconcile()
        }
        reconcileTask = task
        let result = await task.value
        if reconcileTask == task { reconcileTask = nil }
        return result
    }

    private func runReconcile() async -> (any Error)? {
        let today = CalendarDay(now(), calendar: calendar)
        if daysOff.contains(where: { $0 < today }) {
            daysOff = daysOff.filter { $0 >= today }
            persistDaysOff()
        }
        guard scheduler.authorizationState == .authorized else { return nil }
        deferredIDs = []
        var firstError: (any Error)?
        for id in Array(savedItems.keys) {
            // 앞의 알람을 등록하는 사이 삭제 · 끄기가 있었을 수 있으니 매번 다시 확인한다.
            guard let item = savedItems[id], rings(item), !item.isOneTime,
                  pendingCancellations[id] == nil, !registeringIDs.contains(id), needsRegistration(item)
            else { continue }
            do {
                try await schedule(item, token: beginRegistration(id), force: false)
            } catch {
                reportBackgroundFailure(error)
                if firstError == nil { firstError = error }
            }
        }
        cancelUnwantedAlarms()
        return firstError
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
    /// 등록을 기다리는 사이 기존 알람을 삭제하거나 끄면 새 알람도 삭제하거나 끈다.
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
            vanishedOneTimeIDs.remove(item.id)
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
        replacements[item.id] = replacement.id
        do {
            try await register(replacement)
        } catch StoreError.cancelFailed {
            // 등록 중에 새 알람을 지웠지만 취소하지 못했다. 다시 시도하도록 남아 있으니, 기존 알람만 마저 지우고 알린다.
            if replacements[item.id] == replacement.id { try delete(item) }
            throw StoreError.cancelFailed
        } catch {
            if replacements[item.id] == replacement.id { replacements[item.id] = nil }
            throw error
        }
        guard replacements[item.id] == replacement.id else {
            // 그 사이 기존 알람을 삭제했거나 더 새로운 값으로 바꿨다.
            if savedItems[replacement.id] != nil { try delete(replacement) }
            return
        }
        let turnedOff = savedItems[item.id]?.isEnabled == false
        try delete(item)
        if turnedOff { try await setEnabled(replacement, false) }
    }

    /// 알람을 켜거나 끈다. 끄면 AlarmKit 알람만 취소하고 목록에는 남기며, 켜면 같은 ID 로 다시 등록한다.
    /// 끄지 못하면 켜진 상태로 두고 나중에 다시 시도하며, `StoreError.cancelFailed` 를 던진다.
    func setEnabled(_ item: AlarmItem, _ enabled: Bool) async throws {
        guard var stored = savedItems[item.id], stored.isEnabled != enabled else { return }
        stored.isEnabled = enabled
        if enabled {
            try await register(stored)
        } else {
            revokeRegistration(stored.id)
            guard cancelAllAndConfirm(stored.id) else { throw keepForRetry(stored.id, .disable) }
            setPendingCancellation(nil, for: stored.id)
            savedItems[stored.id] = stored
            refreshItems()
            persist()
        }
    }

    /// 사용자가 명시적으로 삭제할 때만 알람을 목록 · AlarmKit 에서 지운다. 울리는 중이면 소리도 끈다.
    /// AlarmKit 에서 취소하지 못하면 목록에 남겨 나중에 다시 시도하고, `StoreError.cancelFailed` 를 던진다.
    func delete(_ item: AlarmItem) throws {
        revokeRegistration(item.id)
        replacements[item.id] = nil
        guard cancelAllAndConfirm(item.id) else { throw keepForRetry(item.id, .delete) }
        setPendingCancellation(nil, for: item.id)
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
        guard scheduler.authorizationState == .authorized else { return }
        for id in affected.map(\.id) {
            // 앞의 알람을 등록하는 사이 삭제 · 끄기가 있었을 수 있으니 매번 다시 확인한다.
            guard let item = savedItems[id], rings(item), pendingCancellations[id] == nil,
                  registeringIDs.contains(id) || isRegistered(id) || bridges[id] != nil
            else { continue }
            do {
                // 다리 알람도 새 사운드로 다시 등록한다.
                try await schedule(item, token: beginRegistration(id), replacingBridges: true)
            } catch {
                reportBackgroundFailure(error)
            }
        }
    }

    // MARK: - Quick alarms (#67)

    /// `date` (버튼을 누른 순간) 에서 정확히 `minutes` 분 뒤 한 번 울리는 알람을 등록한다.
    /// AlarmKit 등록에 실패하면 목록에 넣지 않고 에러를 던진다.
    /// 같은 버튼을 1초 안에 다시 누른 것이면 등록하지 않고 nil 을 돌려준다.
    @discardableResult
    func addQuickAlarm(minutes: Int, at date: Date = .now) async throws -> QuickAlarm? {
        guard !QuickAlarm.isRepeatedTap(at: date, last: lastQuickTaps[minutes]) else { return nil }
        lastQuickTaps[minutes] = date
        let alarm = QuickAlarm(minutes: minutes, after: date, sound: quickAlarmSound)
        #if DEBUG
        if Self.usesSampleData {
            quickAlarms = QuickAlarm.sorted(quickAlarms + [alarm])
            return alarm
        }
        #endif
        let token = beginRegistration(alarm.id)
        do {
            try await ensureAuthorized()
            // 등록과 저장 사이에 앱이 꺼져도 목록에 보이도록 먼저 저장한다. 등록되지 않았다면 다음 실행 때 지워진다.
            registeringQuickAlarms[alarm.id] = alarm
            persistQuickAlarms()
            unconfirmedQuickIDs.insert(alarm.id)
            _ = try await runRegistration(alarm.id, token: token, Self.registration(for: alarm)) { [self] in
                quickAlarms = QuickAlarm.sorted(quickAlarms + [alarm])
                setPendingCancellation(.delete, for: alarm.id)
            }
        } catch {
            endRegistration(alarm.id, token: token)
            registeringQuickAlarms[alarm.id] = nil
            unconfirmedQuickIDs.remove(alarm.id)
            persistQuickAlarms()
            // 등록하지 못했으니 바로 다시 눌러도 받는다.
            if lastQuickTaps[minutes] == date { lastQuickTaps[minutes] = nil }
            throw error
        }
        registeringQuickAlarms[alarm.id] = nil
        quickAlarms = QuickAlarm.sorted(quickAlarms + [alarm])
        persistQuickAlarms()
        return alarm
    }

    /// 빠른 알람을 AlarmKit 에서 취소하고 목록에서 지운다 (토글 끄기 · 밀어서 삭제).
    /// 취소하지 못하면 목록에 남겨 나중에 다시 시도하고, `StoreError.cancelFailed` 를 던진다.
    func deleteQuickAlarm(_ alarm: QuickAlarm) throws {
        #if DEBUG
        if Self.usesSampleData {
            quickAlarms.removeAll { $0.id == alarm.id }
            return
        }
        #endif
        guard cancelAndConfirm(alarm.id) else { throw keepForRetry(alarm.id, .delete) }
        setPendingCancellation(nil, for: alarm.id)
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
        guard scheduler.authorizationState == .authorized else { return }
        for alarm in affected where canReschedule(alarm) {
            await reschedule(alarm, as: QuickAlarm(fireDate: alarm.fireDate, sound: replacement))
        }
    }

    /// `alarm` 을 `updated` (새 ID, 같은 시점) 로 바꿔 등록한다. 취소하지 못한 쪽은 다시 시도하고 알린다 (#72).
    private func reschedule(_ alarm: QuickAlarm, as updated: QuickAlarm) async {
        // 저장은 하지 않는다. 그 사이 앱이 꺼지면 다음 실행 때 새 알람만 남은 알람으로 취소되고 기존 알람이 울린다.
        replacementQuickIDs.insert(updated.id)
        unconfirmedQuickIDs.insert(updated.id)
        defer { replacementQuickIDs.remove(updated.id) }
        let token = beginRegistration(updated.id)
        do {
            _ = try await runRegistration(updated.id, token: token, Self.registration(for: updated)) {}
        } catch {
            unconfirmedQuickIDs.remove(updated.id)
            return // 기존 알람이 그대로 울린다.
        }
        // 등록하는 동안 지웠거나 울리기 시작했으면 새로 등록한 쪽을 취소한다.
        guard canReschedule(alarm), let index = quickAlarms.firstIndex(where: { $0.id == alarm.id }) else {
            if cancelAndConfirm(updated.id) {
                unconfirmedQuickIDs.remove(updated.id)
            } else {
                quickAlarms = QuickAlarm.sorted(quickAlarms + [updated])
                persistQuickAlarms()
                reportBackgroundFailure(keepForRetry(updated.id, .delete))
            }
            return
        }
        quickAlarms[index] = updated
        unconfirmedQuickIDs.remove(alarm.id)
        persistQuickAlarms()
        if !cancelAndConfirm(alarm.id) { reportBackgroundFailure(keepForRetry(alarm.id, .delete)) }
    }

    /// 아직 울릴 시점 전이고 AlarmKit 에서 기다리는 중인지. 삭제하려던 알람은 다시 등록하지 않는다.
    private func canReschedule(_ alarm: QuickAlarm) -> Bool {
        guard alarm.fireDate > .now, pendingCancellations[alarm.id] == nil,
              let alarms = try? scheduler.registeredAlarms()
        else { return false }
        return alarms.contains { $0.id == alarm.id && $0.state == .scheduled }
    }

    // MARK: - 등록 (#72)

    /// 등록을 요청했거나 AlarmKit 의 응답을 기다리는 알람. AlarmKit 목록에 없어도 울린 것으로 보지 않고, 남은 알람으로 취소하지도 않는다.
    private var registeringIDs: Set<UUID> {
        Set(registrationTokens.keys).union(registrationTasks.keys)
    }

    /// 등록을 시작한다. 같은 ID 의 앞선 등록은 무효가 된다.
    private func beginRegistration(_ id: UUID) -> UUID {
        let token = UUID()
        registrationTokens[id] = token
        vanishedOneTimeIDs.remove(id)
        setPendingCancellation(nil, for: id)
        return token
    }

    private func endRegistration(_ id: UUID, token: UUID) {
        if registrationTokens[id] == token { registrationTokens[id] = nil }
    }

    /// 삭제하거나 껐다. 등록을 기다리는 중이면 끝나는 즉시 취소된다.
    private func revokeRegistration(_ id: UUID) {
        registrationTokens[id] = nil
        vanishedOneTimeIDs.remove(id)
    }

    /// AlarmKit 에 등록한다. 등록이 끝났을 때 `token` 이 더 이상 유효하지 않으면(삭제 · 끄기 · 새 요청) 바로 취소하고 false 를 돌려준다.
    /// 그 취소에 실패하면 `onCancelFailure` 로 다시 보이게 하고 `StoreError.cancelFailed` 를 던진다.
    private func runRegistration(
        _ id: UUID,
        token: UUID,
        _ registration: Registration,
        onCancelFailure: @escaping () -> Void
    ) async throws -> Bool {
        while let running = registrationTasks[id] { _ = await running.result }
        guard registrationTokens[id] == token else { return false }
        let task = Task { [self] in
            // 기다리던 쪽이 깨어나기 전에 정리되도록 작업 안에서 끝낸다.
            defer {
                registrationTasks[id] = nil
                endRegistration(id, token: token)
            }
            // AlarmKit 은 이미 등록된 ID 를 거절하므로 먼저 취소한다. 취소하지 못해도 등록돼 있으니 울린다.
            if isRegistered(id), !cancelAndConfirm(id) { return true }
            var failure: (any Error)?
            sessionIDs.insert(id)
            do {
                try await scheduler.schedule(
                    RegisteredAlarm(id: id, state: .scheduled, schedule: registration.schedule, weekdays: registration.weekdays),
                    configuration: registration.configuration()
                )
            } catch {
                failure = error
            }
            if registrationTokens[id] == token {
                if let failure, !isRegistered(id) { throw failure }
                return true
            }
            if failure != nil, !isRegistered(id) { return false }
            // 새 요청이 기다리고 있으면(껐다가 바로 다시 켬) 그쪽이 다시 취소하고 등록한다.
            if !cancelAndConfirm(id), registrationTokens[id] == nil {
                onCancelFailure()
                scheduleRetry()
                throw StoreError.cancelFailed
            }
            return false
        }
        registrationTasks[id] = task
        return try await task.value
    }

    /// 저장된 알람을 AlarmKit 에 등록한다. 쉬는 날이 걸린 출근 알람은 `DayOffPlan` 대로 다리 알람까지 맞춘다 (#82).
    ///
    /// 순서는 다리 알람 등록 → 매주 반복 → 필요 없어진 다리 알람 취소다. 중간에 멈춰도 울려야 할 날이 비지 않는다
    /// (잠깐 겹칠 수는 있다). 다리 알람을 하나라도 등록하지 못하면 이번에 넣은 것을 되돌리고 매주 반복은 건드리지 않는다.
    /// - Parameters:
    ///   - replacingBridges: 사운드처럼 알람 설정이 바뀌어 다리 알람을 모두 새로 등록해야 하는지
    ///   - force: false 면 매주 반복이 이미 맞게 등록돼 있을 때 다시 등록하지 않는다
    private func schedule(_ item: AlarmItem, token: UUID, replacingBridges: Bool = false, force: Bool = true) async throws {
        let onCancelFailure = { [self] in
            if savedItems[item.id] == nil {
                savedItems[item.id] = item
                setPendingCancellation(.delete, for: item.id)
            } else if savedItems[item.id]?.isEnabled == false {
                savedItems[item.id]?.isEnabled = true
                setPendingCancellation(.disable, for: item.id)
            }
            refreshItems()
            persist()
        }
        if item.isOneTime {
            let registration = Self.registration(for: item, weekdays: [], now: now(), calendar: calendar)
            _ = try await runRegistration(item.id, token: token, registration, onCancelFailure: onCancelFailure)
            return
        }

        let plan = plan(for: item)
        let existing = bridges[item.id] ?? []
        let kept = replacingBridges ? [] : existing.filter {
            plan.fixedDates.contains($0.fireDate) && $0.isLast == plan.lastDates.contains($0.fireDate)
        }
        let obsolete = existing.filter { !kept.contains($0) }
        var added: [BridgeAlarm] = []
        do {
            let registered = Set(((try? scheduler.registeredAlarms()) ?? []).map(\.id))
            for date in plan.fixedDates {
                var bridge = kept.first { $0.fireDate == date }
                if let bridge, registered.contains(bridge.id) || registeringIDs.contains(bridge.id) { continue }
                if bridge == nil {
                    let new = BridgeAlarm(id: UUID(), fireDate: date, isLast: plan.lastDates.contains(date))
                    bridges[item.id, default: []].append(new)
                    persistBridges()
                    added.append(new)
                    bridge = new
                }
                guard let bridge else { continue }
                _ = try await runRegistration(
                    bridge.id,
                    token: beginRegistration(bridge.id),
                    Self.registration(forBridge: item, date: bridge.fireDate, isLast: bridge.isLast)
                ) {}
                // 그 사이 삭제하거나 껐으면 그쪽이 다리 알람까지 정리했다.
                guard registrationTokens[item.id] == token else { return }
            }
        } catch {
            for bridge in added {
                bridges[item.id]?.removeAll { $0.id == bridge.id }
                revokeRegistration(bridge.id)
                // 취소하지 못해도 더는 필요한 알람이 아니라서 `cancelUnwantedAlarms` 가 다시 취소한다.
                if !cancelAndConfirm(bridge.id) { scheduleRetry() }
            }
            persistBridges()
            endRegistration(item.id, token: token)
            throw error
        }

        guard registrationTokens[item.id] == token else { return }
        if !force, let current = registeredAlarm(item.id), current.state != .scheduled,
           plan.weeklyDays.isEmpty || !weeklyMatches(current, item, plan) {
            // 지금 바꾸면 울림이나 다시 알림이 끊긴다. 끝난 뒤에 맞추고, 그때까지 다리 알람도 취소하지 않는다.
            deferredIDs.insert(item.id)
            endRegistration(item.id, token: token)
            return
        }
        if plan.weeklyDays.isEmpty {
            // 모든 요일을 다리 알람이 잇는다. 매주 반복은 등록하지 않는다.
            endRegistration(item.id, token: token)
            if registeredAlarm(item.id)?.state == .scheduled, !cancelAndConfirm(item.id) {
                scheduleRetry()
                throw StoreError.cancelFailed
            }
        } else if force || needsWeeklyRegistration(item, plan) {
            weeklyAttempts[item.id] = plan.weeklyDays
            let registration = Self.registration(for: item, weekdays: plan.weeklyDays, now: now(), calendar: calendar)
            guard try await runRegistration(item.id, token: token, registration, onCancelFailure: onCancelFailure) else { return }
        } else {
            endRegistration(item.id, token: token)
        }

        for bridge in obsolete {
            let current = registeredAlarm(bridge.id)
            // 울리는 중이거나 다시 알림을 기다리면 그대로 끝나게 둔다. 그 사이 알람을 끄거나 지우면 함께 취소되도록 계속 기억한다.
            if isActive(bridge, current) { continue }
            bridges[item.id]?.removeAll { $0.id == bridge.id }
            guard current != nil else { continue }
            revokeRegistration(bridge.id)
            if !cancelAndConfirm(bridge.id) { scheduleRetry() }
        }
        if bridges[item.id]?.isEmpty == true { bridges[item.id] = nil }
        persistBridges()
    }

    /// 매주 반복 알람을 `plan` 의 요일로 (다시) 등록해야 하는지
    private func needsWeeklyRegistration(_ item: AlarmItem, _ plan: DayOffPlan) -> Bool {
        guard let current = registeredAlarm(item.id) else { return true }
        return current.state == .scheduled && !weeklyMatches(current, item, plan)
    }

    /// 등록된 매주 반복 알람의 요일이 `plan` 과 같은지. AlarmKit 이 요일을 알려 주지 않으면
    /// 이번 실행에서 마지막으로 등록한 요일(없으면 알람의 요일 전체)로 본다.
    private func weeklyMatches(_ current: RegisteredAlarm, _ item: AlarmItem, _ plan: DayOffPlan) -> Bool {
        let days = current.weekdays ?? weeklyAttempts[item.id] ?? Set(AlarmWeekday.effectiveDays(for: item.weekdays))
        return days == plan.weeklyDays
    }

    private func registeredAlarm(_ id: UUID) -> RegisteredAlarm? {
        ((try? scheduler.registeredAlarms()) ?? []).first { $0.id == id }
    }

    /// 알람과 그 다리 알람을 모두 취소하고 정말 사라졌는지 확인한다. 하나라도 남으면 false.
    private func cancelAllAndConfirm(_ id: UUID) -> Bool {
        var isCancelled = cancelAndConfirm(id)
        for bridge in bridges[id] ?? [] {
            revokeRegistration(bridge.id)
            if cancelAndConfirm(bridge.id) {
                bridges[id]?.removeAll { $0.id == bridge.id }
            } else {
                isCancelled = false
            }
        }
        if bridges[id]?.isEmpty == true { bridges[id] = nil }
        persistBridges()
        return isCancelled
    }

    // MARK: - 취소 (#72)

    /// AlarmKit 에 등록돼 있는지. 목록을 읽을 수 없으면 false.
    private func isRegistered(_ id: UUID) -> Bool {
        ((try? scheduler.registeredAlarms()) ?? []).contains { $0.id == id }
    }

    /// AlarmKit 에서 취소하고 정말 사라졌는지 확인한다. 울리는 중이면 소리부터 끈다.
    /// 처음부터 등록돼 있지 않았다면 성공이다.
    private func cancelAndConfirm(_ id: UUID) -> Bool {
        let before = try? scheduler.registeredAlarms().first { $0.id == id }
        if before?.state == .alerting { try? scheduler.stop(id: id) }
        var isCancelled = false
        do {
            try scheduler.cancel(id: id)
            isCancelled = true
        } catch {
            // 등록되지 않은 알람을 취소해도 에러가 나므로 아래에서 목록으로 판단한다.
        }
        // 권한이 없으면 울리지 않는다. 다시 허용됐을 때 남아 있으면 `cancelUnwantedAlarms` 가 취소한다.
        guard scheduler.authorizationState == .authorized else { return true }
        guard let alarms = try? scheduler.registeredAlarms() else { return isCancelled }
        return !alarms.contains { $0.id == id }
    }

    /// 취소하지 못한 알람을 목록에 남기고 다시 시도하게 한다. 던질 에러를 돌려준다.
    private func keepForRetry(_ id: UUID, _ kind: PendingCancellation) -> StoreError {
        setPendingCancellation(kind, for: id)
        scheduleRetry()
        return .cancelFailed
    }

    private func setPendingCancellation(_ kind: PendingCancellation?, for id: UUID) {
        guard pendingCancellations[id] != kind else { return }
        pendingCancellations[id] = kind
        defaults.set(try? JSONEncoder().encode(pendingCancellations), forKey: pendingCancellationsKey)
    }

    /// 취소하지 못했던 알람과, AlarmKit 에만 남아 있는 알람을 취소한다. 실패하면 나중에 다시 시도한다.
    /// 늦게 도착한 목록이 아니라 지금 AlarmKit 에서 읽은 목록으로만 판단한다.
    /// - Returns: 더 취소할 알람이 남지 않았는지
    @discardableResult
    private func cancelUnwantedAlarms() -> Bool {
        guard scheduler.authorizationState == .authorized,
              let alarms = try? scheduler.registeredAlarms()
        else { return pendingCancellations.isEmpty }
        var isDone = true
        for (id, kind) in pendingCancellations {
            guard cancelAllAndConfirm(id) else {
                isDone = false
                continue
            }
            setPendingCancellation(nil, for: id)
            switch kind {
            case .delete:
                savedItems[id] = nil
                if quickAlarms.contains(where: { $0.id == id }) { removeQuickAlarms([id]) }
            case .disable:
                savedItems[id]?.isEnabled = false
            }
            refreshItems()
            persist()
        }
        let orphans = Self.orphanedAlarmIDs(
            in: alarms,
            // 취소를 다시 시도하는 알람은 위에서 처리했다.
            wantedIDs: Set(savedItems.values.filter(rings).map(\.id))
                .union(quickAlarms.map(\.id))
                // 등록은 끝났지만 아직 목록에 넣기 전인 빠른 알람
                .union(registeringQuickAlarms.keys)
                .union(replacementQuickIDs)
                .union(pendingCancellations.keys)
                // 울리는 알람의 다리 알람 (#82). 끄거나 지운 알람의 다리 알람은 남은 알람으로 취소된다.
                .union(bridges.filter { savedItems[$0.key].map(rings) == true }.values.joined().map(\.id)),
            registeringIDs: registeringIDs,
            ownedIDs: isStorageTrusted ? nil : sessionIDs,
            now: .now
        )
        for id in orphans where !cancelAndConfirm(id) { isDone = false }
        if !isDone { scheduleRetry() }
        return isDone
    }

    /// AlarmKit 에 남아 있지만 울리면 안 되는 알람(지웠거나 꺼 둔 알람)의 ID.
    /// 조금이라도 불확실하면 넣지 않는다:
    /// - 요리 타이머. ID 를 몰라도(등록 중이거나 저장소를 아직 안 읽었어도) 울릴 시각이 없는 것으로 구분한다.
    /// - 등록 중인 알람 (`registeringIDs`)
    /// - 울리는 중 · 다시 알림을 기다리는 중 · 일시정지. 1.1.0 이 울리기 시작할 때 목록에서 뺀 빠른 알람도 계속 울려야 한다.
    /// - 울릴 시점이 이미 된 알람. AlarmKit 이 아직 울림 상태로 바꾸지 않았을 수 있다 (시뮬레이터에서 보통 약 10ms, 그때 다른 알람을 등록하면 약 2초).
    /// - `ownedIDs` 를 넘겼으면 그 밖의 알람 (저장된 알람을 읽지 못해 우리가 등록한 것만 확신할 수 있을 때)
    nonisolated static func orphanedAlarmIDs(
        in alarms: some Sequence<RegisteredAlarm>,
        wantedIDs: Set<UUID>,
        registeringIDs: Set<UUID>,
        ownedIDs: Set<UUID>?,
        now: Date
    ) -> Set<UUID> {
        Set(alarms.filter { alarm in
            guard alarm.state == .scheduled,
                  !wantedIDs.contains(alarm.id),
                  !registeringIDs.contains(alarm.id),
                  ownedIDs?.contains(alarm.id) ?? true
            else { return false }
            return switch alarm.schedule {
            case .timer: false
            case .fixed(let date): date > now
            case .repeating: true
            }
        }.map(\.id))
    }

    /// 저장된 알람을 믿을 수 있는지. 알람을 하나라도 추가한 적이 있으면 둘 중 하나는 있다.
    /// 둘 다 없으면 새로 설치했거나 (기기를 켠 뒤 잠금을 풀기 전처럼) 저장소를 읽을 수 없는 것이고,
    /// 해석하지 못하는 값이 있으면 거기 있던 알람을 남은 알람으로 착각할 수 있다.
    nonisolated static func isTrusted(items: Data?, quickAlarms: Data?) -> Bool {
        guard items != nil || quickAlarms != nil else { return false }
        if let items, (try? JSONDecoder().decode([AlarmItem].self, from: items)) == nil { return false }
        if let quickAlarms, (try? JSONDecoder().decode([QuickAlarm].self, from: quickAlarms)) == nil { return false }
        return true
    }

    /// 간격을 늘려 가며 다시 취소한다. 모두 실패하면 다음 알람 변경 · 앱을 다시 열 때 시도한다.
    private func scheduleRetry() {
        guard retryTask == nil else { return }
        retryTask = Task { [weak self, retryDelays] in
            for delay in retryDelays {
                try? await Task.sleep(for: delay)
                guard let self else { return }
                if cancelUnwantedAlarms() { break }
            }
            self?.retryTask = nil
        }
    }

    /// 화면에서 기다리지 않는 작업의 오류. 취소하지 못한 것만 알린다.
    private func reportBackgroundFailure(_ error: any Error) {
        if case StoreError.cancelFailed = error { backgroundCancelFailures += 1 }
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
    ///
    /// 앞의 알람을 등록하는 사이 삭제 · 끄기가 있었을 수 있으니 알람마다 저장된 값을 다시 읽는다.
    private func applyCommuteSchedule() async throws {
        var firstError: (any Error)?
        for id in Array(savedItems.keys) {
            guard let item = savedItems[id], item.group.isCommute, replacements[id] == nil else { continue }
            let days = commuteWeekdays(for: item.group)
            do {
                if days.isEmpty {
                    revokeRegistration(id)
                    if !cancelAllAndConfirm(id) {
                        // 켜진 채로 두어도 `rings` 가 false 라 `cancelUnwantedAlarms` 가 다시 취소한다.
                        scheduleRetry()
                        throw StoreError.cancelFailed
                    }
                } else if pendingCancellations[id] != nil {
                    continue // 삭제하거나 끄려던 알람을 새로 등록하지 않는다.
                } else if item.weekdays != days {
                    var rescheduled = item
                    rescheduled.weekdays = days
                    try await update(item, with: rescheduled)
                } else if item.isEnabled, !registeringIDs.contains(id), !isRegistered(id), bridges[id] == nil {
                    // 다리 알람이 있는 알람은 `reconcileRegistrations` 가 다시 알림을 끊지 않고 맞춘다.
                    try await register(item)
                }
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        if let firstError { throw firstError }
    }

    /// AlarmKit 에 등록하고 로컬 목록에 저장한다. 반복 요일이 있으면 매주 반복, "반복 안 함" 이면 다음에 오는 그 시각에 한 번.
    /// 등록에 실패하면 저장소를 등록 전 상태로 되돌린다 (꺼 둔 알람을 켜다 실패하면 꺼진 상태로 남는다).
    /// 요일이 없는 출근 하위 그룹의 알람은 AlarmKit 에 등록하지 않고 목록에만 저장한다.
    /// 등록을 기다리는 사이 삭제하거나 끄면 그 결과를 그대로 둔다 (되돌리지 않는다).
    private func register(_ item: AlarmItem) async throws {
        var item = item
        if item.label.isEmpty { item.label = "알람" }

        if isSilenced(item) {
            revokeRegistration(item.id)
            savedItems[item.id] = item
            refreshItems()
            persist()
            if !cancelAllAndConfirm(item.id) {
                scheduleRetry()
                throw StoreError.cancelFailed
            }
            return
        }

        let token = beginRegistration(item.id)
        do {
            try await ensureAuthorized()
        } catch {
            endRegistration(item.id, token: token)
            throw error
        }
        guard registrationTokens[item.id] == token else { return }

        let previous = savedItems[item.id]
        savedItems[item.id] = item
        persist()
        do {
            try await schedule(item, token: token)
            refreshItems()
        } catch StoreError.cancelFailed {
            throw StoreError.cancelFailed
        } catch {
            savedItems[item.id] = previous
            refreshItems()
            persist()
            throw error
        }
    }

    /// 알람 하나의 등록 내용.
    /// "반복 안 함" 일반 알람은 다음에 오는 그 시각에 한 번만 울리고(울린 뒤 AlarmKit 에서 사라진다),
    /// 그 외에는 `weekdays` 로 매주 반복해 울린 뒤에도 남는다.
    private nonisolated static func registration(
        for item: AlarmItem,
        weekdays: Set<AlarmWeekday>,
        now: Date,
        calendar: Calendar
    ) -> Registration {
        let snoozeMinutes = item.snoozeEnabled ? item.snoozeMinutes : nil
        if item.isOneTime {
            let date = item.nextOccurrence(after: now, calendar: calendar)
            return Registration(schedule: .fixed(date)) {
                configuration(schedule: .fixed(date), title: item.label, snoozeMinutes: snoozeMinutes, sound: item.sound)
            }
        }
        let days = weekdays.sorted()
        return Registration(schedule: .repeating, weekdays: weekdays) {
            configuration(
                schedule: .relative(.init(time: .init(hour: item.hour, minute: item.minute), repeats: .weekly(days.map(\.localeWeekday)))),
                title: item.label,
                snoozeMinutes: snoozeMinutes,
                sound: item.sound
            )
        }
    }

    /// 다리 알람의 등록 내용. 알람과 같은 레이블 · 다시 알림 · 사운드로 `date` 에 한 번 울린다.
    /// 그 요일의 마지막 다리 알람은 이 뒤로 앱을 열어야 울린다는 안내를 제목에 붙인다.
    private nonisolated static func registration(forBridge item: AlarmItem, date: Date, isLast: Bool) -> Registration {
        Registration(schedule: .fixed(date)) {
            configuration(
                schedule: .fixed(date),
                title: isLast ? bridgeWarningTitle(label: item.label) : item.label,
                snoozeMinutes: item.snoozeEnabled ? item.snoozeMinutes : nil,
                sound: item.sound
            )
        }
    }

    /// 마지막 다리 알람이 울릴 때 보이는 제목
    nonisolated static func bridgeWarningTitle(label: String) -> String {
        "링링을 열어 주세요 · \(label)"
    }

    /// 빠른 알람의 등록 내용. 초까지 포함한 시점에 등록할 때의 사운드로 울리고, "다시 알림" 을 누르면 5분 뒤 다시 울린다.
    private nonisolated static func registration(for alarm: QuickAlarm) -> Registration {
        Registration(schedule: .fixed(alarm.fireDate)) {
            configuration(schedule: .fixed(alarm.fireDate), title: QuickAlarm.title, snoozeMinutes: QuickAlarm.snoozeMinutes, sound: alarm.sound)
        }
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
        switch scheduler.authorizationState {
        case .authorized:
            authorizationState = .authorized
        case .notDetermined:
            let state = try await scheduler.requestAuthorization()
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
    /// 빠른 알람만 예외로, 울림이 끝나 AlarmKit 에서 사라지면 목록에서 지운다.
    ///
    /// 받은 목록은 예전 것일 수 있어, 지금 AlarmKit 에서 다시 읽은 목록에도 없을 때만 사라진 것으로 본다 (#72).
    private func sync(with snapshot: [RegisteredAlarm]) {
        let current = scheduler.authorizationState == .authorized ? try? scheduler.registeredAlarms() : nil
        let alarms = snapshot + (current ?? [])
        if let current { restoreVanishedAlarms(in: current) }
        removeFinishedQuickAlarms(
            states: current == nil ? nil : Dictionary(alarms.map { ($0.id, $0.state) }) { $1 }
        )
        if current != nil {
            let fired = Self.firedOneTimeIDs(
                in: savedItems.values,
                liveIDs: Set(alarms.map(\.id)).union(registeringIDs)
            )
            for id in fired {
                savedItems[id]?.isEnabled = false
            }
            vanishedOneTimeIDs.formUnion(fired)
            if !fired.isEmpty { persist() }
        }
        refreshItems()
    }

    /// 사라진 줄 알고 지우거나 꺼 둔 알람이 AlarmKit 에 아직 예약돼 있으면 목록에 되돌린다.
    private func restoreVanishedAlarms(in alarms: [RegisteredAlarm]) {
        for alarm in alarms where alarm.state == .scheduled {
            if let quickAlarm = vanishedQuickAlarms.removeValue(forKey: alarm.id) {
                quickAlarms = QuickAlarm.sorted(quickAlarms + [quickAlarm])
                persistQuickAlarms()
            }
            if vanishedOneTimeIDs.remove(alarm.id) != nil {
                savedItems[alarm.id]?.isEnabled = true
                persist()
            }
        }
    }

    /// 켜져 있지만 AlarmKit 에 없는 "반복 안 함" 알람(= 이미 울린 알람)의 ID.
    /// `liveIDs` 에는 AlarmKit 에 남아 있거나 등록 중인 알람 ID 를 넘긴다.
    nonisolated static func firedOneTimeIDs(in items: some Sequence<AlarmItem>, liveIDs: Set<UUID>) -> Set<UUID> {
        Set(items.filter { $0.isEnabled && $0.isOneTime && !liveIDs.contains($0.id) }.map(\.id))
    }

    /// 울림이 끝난 빠른 알람의 ID.
    /// - AlarmKit 에 남아 있으면 끝나지 않았다 (울리기 전 · 울리는 중 · 다시 알림을 기다리는 중).
    /// - 없는데 울릴 시점이 지났으면 끝난 것이다 (앱이 꺼져 있는 동안 울린 경우 포함).
    /// - 울릴 시점 전에 AlarmKit 에서 사라졌어도 끝난 것이다.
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
            if states?[alarm.id] != nil { return false }
            if alarm.fireDate <= now { return true }
            return states != nil && !unconfirmedIDs.contains(alarm.id)
        }.map(\.id))
    }

    /// 끝난 빠른 알람을 목록에서 지운다. AlarmKit 에는 이미 없으므로 취소하지 않는다.
    private func removeFinishedQuickAlarms(states: [UUID: Alarm.State]?) {
        if let states { unconfirmedQuickIDs.subtract(states.keys) }
        let finished = Self.finishedQuickAlarmIDs(
            in: quickAlarms,
            states: states,
            unconfirmedIDs: unconfirmedQuickIDs,
            now: .now
        )
        for alarm in quickAlarms where finished.contains(alarm.id) && alarm.fireDate > .now && states?[alarm.id] == nil {
            vanishedQuickAlarms[alarm.id] = alarm
        }
        if !finished.isEmpty { removeQuickAlarms(finished) }
        let ids = Set(quickAlarms.map(\.id))
        let current = (states ?? [:]).filter { ids.contains($0.key) }
        if quickAlarmStates != current { quickAlarmStates = current }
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
        let data = try? JSONEncoder().encode(quickAlarms + registeringQuickAlarms.values)
        defaults.set(data, forKey: quickAlarmsKey)
    }

    private func loadDaysOff() {
        if let data = defaults.data(forKey: daysOffKey), let decoded = try? JSONDecoder().decode(Set<CalendarDay>.self, from: data) {
            let today = CalendarDay(now(), calendar: calendar)
            daysOff = decoded.filter { $0 >= today }
        }
        if let data = defaults.data(forKey: bridgesKey), let decoded = try? JSONDecoder().decode([UUID: [BridgeAlarm]].self, from: data) {
            bridges = decoded
            updateBridgeWarningDates()
        }
    }

    private func persistDaysOff() {
        defaults.set(try? JSONEncoder().encode(daysOff), forKey: daysOffKey)
    }

    private func persistBridges() {
        defaults.set(try? JSONEncoder().encode(bridges), forKey: bridgesKey)
        updateBridgeWarningDates()
    }

    private func updateBridgeWarningDates() {
        let dates = bridges.values.joined().filter(\.isLast).map(\.fireDate).sorted()
        if bridgeWarningDates != dates { bridgeWarningDates = dates }
    }

    private func loadPendingCancellations() {
        guard let data = defaults.data(forKey: pendingCancellationsKey),
              let decoded = try? JSONDecoder().decode([UUID: PendingCancellation].self, from: data)
        else { return }
        pendingCancellations = decoded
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
        daysOff = [CalendarDay(.now).adding(days: 1)]
        refreshItems()
    }
    #endif
}
