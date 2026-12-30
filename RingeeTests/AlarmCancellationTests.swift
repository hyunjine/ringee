import AlarmKit
import Foundation
import Testing
@testable import Ringee

/// 등록 지연 · 취소 실패 · 늦은 목록을 마음대로 만들 수 있는 가짜 AlarmKit.
/// 실제 AlarmKit 처럼 등록되지 않은 ID 의 취소와 이미 등록된 ID 의 등록은 에러를 던진다.
private final class FakeAlarmScheduler: AlarmScheduling {
    struct Failure: Error {}

    var authorizationState: AlarmManager.AuthorizationState = .authorized
    var alarms: [UUID: RegisteredAlarm] = [:]
    var cancelFails = false
    var listFails = false
    var scheduleError: (any Error)?
    /// true 면 `release()` 할 때까지 등록이 끝나지 않는다.
    var holdsSchedule = false
    /// 고정 알람을 이만큼 등록한 뒤부터 실패한다.
    var failsFixedAfter: Int?
    /// 등록이 끝나 돌려주기 직전에 부른다.
    var onScheduled: (() -> Void)?
    /// 등록한 순서 (실패한 것은 빼고)
    private(set) var scheduled: [UUID] = []
    private(set) var stopped: [UUID] = []
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var updates: AsyncStream<[RegisteredAlarm]>.Continuation?

    var waitingCount: Int { waiting.count }

    func requestAuthorization() async throws -> AlarmManager.AuthorizationState { authorizationState }

    func schedule(_ alarm: RegisteredAlarm, configuration: sending AlarmManager.AlarmConfiguration<RingeeAlarmMetadata>) async throws {
        let id = alarm.id
        if holdsSchedule { await withCheckedContinuation { waiting.append($0) } }
        if let scheduleError { throw scheduleError }
        if let failsFixedAfter, case .fixed = alarm.schedule {
            guard failsFixedAfter > 0 else { throw Failure() }
            self.failsFixedAfter = failsFixedAfter - 1
        }
        guard alarms[id] == nil else { throw Failure() }
        alarms[id] = alarm
        scheduled.append(id)
        onScheduled?()
    }

    func cancel(id: UUID) throws {
        guard !cancelFails, alarms.removeValue(forKey: id) != nil else { throw Failure() }
    }

    func stop(id: UUID) throws {
        stopped.append(id)
        if alarms[id]?.schedule == .repeating { alarms[id]?.state = .scheduled } else { alarms[id] = nil }
    }

    func registeredAlarms() throws -> [RegisteredAlarm] {
        if listFails { throw Failure() }
        return Array(alarms.values)
    }

    func alarmUpdates() -> AsyncStream<[RegisteredAlarm]> {
        AsyncStream { updates = $0 }
    }

    func authorizationUpdates() -> AsyncStream<AlarmManager.AuthorizationState> {
        AsyncStream { $0.finish() }
    }

    // MARK: - 테스트에서 조작

    func put(_ id: UUID, _ state: Alarm.State = .scheduled, _ schedule: RegisteredAlarm.Schedule = .repeating) {
        alarms[id] = RegisteredAlarm(id: id, state: state, schedule: schedule)
    }

    /// 가장 먼저 기다리던 등록 하나를 끝낸다.
    func release() { waiting.removeFirst().resume() }

    /// 알람 변경 알림을 보낸다. `snapshot` 을 넘기면 지금 목록과 다른 (늦거나 불완전한) 목록을 보낸다.
    func send(_ snapshot: [RegisteredAlarm]? = nil) { updates?.yield(snapshot ?? Array(alarms.values)) }

    var isObserved: Bool { updates != nil }
}

/// 조건이 맞을 때까지 다른 작업에 차례를 넘긴다.
@MainActor
private func wait(until condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
    let deadline = ContinuousClock.now + .seconds(5)
    while !condition(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(1)) }
    #expect(condition(), "시간 초과", sourceLocation: sourceLocation)
}

/// 이미 보낸 알림 · 시작한 작업이 처리될 시간을 준다 ("아무 일도 없어야 한다" 를 확인할 때).
@MainActor
private func settle() async {
    try? await Task.sleep(for: .milliseconds(50))
}

@MainActor
private struct Harness {
    let defaults: UserDefaults
    let scheduler = FakeAlarmScheduler()

    init(items: [AlarmItem]? = [], quickAlarms: [QuickAlarm]? = nil) throws {
        let suite = "RingeeTests.\(UUID().uuidString)"
        defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        if let items { defaults.set(try JSONEncoder().encode(items), forKey: "ringee.alarmItems") }
        if let quickAlarms { defaults.set(try JSONEncoder().encode(quickAlarms), forKey: "ringee.quickAlarms") }
        for item in items ?? [] where item.isEnabled { scheduler.put(item.id) }
        for alarm in quickAlarms ?? [] { scheduler.put(alarm.id, .scheduled, .fixed(alarm.fireDate)) }
    }

    /// 재시도는 기본으로 끈다 (테스트가 끝날 때까지 일어나지 않는 간격).
    func makeStore(retryDelays: [Duration] = [.seconds(600)], now: @escaping () -> Date = { .now }) -> AlarmStore {
        AlarmStore(defaults: defaults, scheduler: scheduler, retryDelays: retryDelays, now: now)
    }

    func makeObservingStore() async -> AlarmStore {
        let store = makeStore()
        store.startObserving()
        await wait { scheduler.isObserved }
        await settle()
        return store
    }

    func savedItems() throws -> [AlarmItem] {
        try JSONDecoder().decode([AlarmItem].self, from: #require(defaults.data(forKey: "ringee.alarmItems")))
    }

    func savedQuickAlarms() throws -> [QuickAlarm] {
        try JSONDecoder().decode([QuickAlarm].self, from: #require(defaults.data(forKey: "ringee.quickAlarms")))
    }
}

private func makeItem(_ label: String = "기상", weekdays: Set<AlarmWeekday> = AlarmWeekday.everyDay, isEnabled: Bool = true, group: AlarmGroup = .general) -> AlarmItem {
    AlarmItem(hour: 7, minute: 0, weekdays: weekdays, label: label, sound: .bell, isEnabled: isEnabled, group: group)
}

// MARK: - 취소 확인

@MainActor
struct AlarmCancelFailureTests {
    @Test func deleteFailureKeepsRowAndRetries() throws {
        let item = makeItem()
        let harness = try Harness(items: [item])
        let store = harness.makeStore()
        harness.scheduler.cancelFails = true
        #expect(throws: AlarmStore.StoreError.cancelFailed) { try store.delete(item) }
        #expect(store.items == [item])
        #expect(try harness.savedItems() == [item])
    }

    @Test func failedDeleteIsFinishedByRetry() async throws {
        let item = makeItem()
        let harness = try Harness(items: [item])
        let store = harness.makeStore(retryDelays: [.milliseconds(5), .milliseconds(5), .milliseconds(5), .seconds(1)])
        harness.scheduler.cancelFails = true
        #expect(throws: AlarmStore.StoreError.cancelFailed) { try store.delete(item) }
        await settle()
        #expect(store.items == [item])
        harness.scheduler.cancelFails = false
        await wait { store.items.isEmpty }
        #expect(harness.scheduler.alarms.isEmpty)
        #expect(try harness.savedItems().isEmpty)
    }

    @Test func turnOffFailureKeepsToggleOnThenTurnsOffAfterRelaunch() async throws {
        let item = makeItem()
        let harness = try Harness(items: [item])
        let store = harness.makeStore()
        harness.scheduler.cancelFails = true
        await #expect(throws: AlarmStore.StoreError.cancelFailed) { try await store.setEnabled(item, false) }
        #expect(store.items.first?.isEnabled == true)

        harness.scheduler.cancelFails = false
        let relaunched = await harness.makeObservingStore()
        #expect(relaunched.items.map(\.isEnabled) == [false])
        #expect(harness.scheduler.alarms.isEmpty)
        #expect(harness.scheduler.scheduled.isEmpty)
    }

    @Test func failedDeleteIsFinishedByAlarmUpdate() async throws {
        let quick = QuickAlarm(minutes: 5, after: .now)
        let harness = try Harness(quickAlarms: [quick])
        let store = await harness.makeObservingStore()
        harness.scheduler.cancelFails = true
        #expect(throws: AlarmStore.StoreError.cancelFailed) { try store.deleteQuickAlarm(quick) }
        #expect(store.quickAlarms == [quick])
        harness.scheduler.cancelFails = false
        harness.scheduler.send()
        await wait { store.quickAlarms.isEmpty }
        #expect(harness.scheduler.alarms.isEmpty)
    }

    /// AlarmKit 에 없는 알람은 취소가 에러를 던져도 성공이다.
    @Test func notRegisteredIsSuccess() async throws {
        let deleted = makeItem("삭제"), disabled = makeItem("끄기")
        let harness = try Harness(items: [deleted, disabled])
        let store = harness.makeStore()
        harness.scheduler.alarms = [:]
        try store.delete(deleted)
        try await store.setEnabled(disabled, false)
        #expect(store.items.map(\.id) == [disabled.id])
        #expect(store.items.first?.isEnabled == false)
    }

    /// 취소는 실패했고 목록도 읽을 수 없으면 사라졌다고 확신할 수 없다.
    @Test func unreadableListAfterFailedCancelIsFailure() throws {
        let item = makeItem()
        let harness = try Harness(items: [item])
        let store = harness.makeStore()
        harness.scheduler.cancelFails = true
        harness.scheduler.listFails = true
        #expect(throws: AlarmStore.StoreError.cancelFailed) { try store.delete(item) }
        #expect(store.items == [item])
    }

    @Test func deletingAlertingAlarmStopsSound() throws {
        let item = makeItem()
        let harness = try Harness(items: [item])
        let store = harness.makeStore()
        harness.scheduler.put(item.id, .alerting)
        try store.delete(item)
        #expect(harness.scheduler.stopped == [item.id])
        #expect(harness.scheduler.alarms.isEmpty)
        #expect(store.items.isEmpty)
    }

    /// 새 값은 등록했지만 기존 알람을 취소하지 못하면 둘 다 보인다.
    @Test func updateKeepsOldRowWhenCancelFails() async throws {
        let item = makeItem("이전")
        let harness = try Harness(items: [item])
        let store = harness.makeStore()
        harness.scheduler.cancelFails = true
        await #expect(throws: AlarmStore.StoreError.cancelFailed) { try await store.update(item, with: makeItem("새 값")) }
        #expect(Set(store.items.map(\.label)) == ["이전", "새 값"])
        #expect(harness.scheduler.alarms.count == 2)
    }

    /// 지우지 못해 남아 있는 출근 알람을 요일 변경이 되살리지 않는다.
    @Test func commuteChangeDoesNotReviveFailedDelete() async throws {
        let item = makeItem(weekdays: [.monday], group: .office)
        let harness = try Harness(items: [item])
        let store = await harness.makeObservingStore()
        harness.scheduler.cancelFails = true
        #expect(throws: AlarmStore.StoreError.cancelFailed) { try store.delete(item) }
        try await store.setCommuteWeekdays([.tuesday], for: .office)
        #expect(harness.scheduler.scheduled.isEmpty)
        harness.scheduler.cancelFails = false
        harness.scheduler.send()
        await wait { store.items.isEmpty }
        #expect(harness.scheduler.alarms.isEmpty)
    }
}

// MARK: - 등록 중 삭제 · 끄기

@MainActor
struct AlarmInFlightTests {
    @Test func deleteWhileTurningOn() async throws {
        let item = makeItem(isEnabled: false)
        let harness = try Harness(items: [item])
        let store = await harness.makeObservingStore()
        harness.scheduler.holdsSchedule = true
        let turningOn = Task { try await store.setEnabled(item, true) }
        await wait { harness.scheduler.waitingCount == 1 }
        try store.delete(item)
        #expect(store.items.isEmpty)
        harness.scheduler.release()
        try await turningOn.value
        #expect(harness.scheduler.scheduled == [item.id])
        #expect(harness.scheduler.alarms.isEmpty)
        #expect(store.items.isEmpty)
        #expect(try harness.savedItems().isEmpty)
    }

    /// 등록이 실패해도 삭제한 알람을 되살리지 않는다.
    @Test func deleteWhileRegistrationFails() async throws {
        let item = makeItem(isEnabled: false)
        let harness = try Harness(items: [item])
        let store = harness.makeStore()
        harness.scheduler.holdsSchedule = true
        let turningOn = Task { try await store.setEnabled(item, true) }
        await wait { harness.scheduler.waitingCount == 1 }
        try store.delete(item)
        harness.scheduler.scheduleError = FakeAlarmScheduler.Failure()
        harness.scheduler.release()
        try await turningOn.value
        #expect(store.items.isEmpty)
        #expect(try harness.savedItems().isEmpty)
    }

    @Test func turnOffWhileTurningOn() async throws {
        let item = makeItem(isEnabled: false)
        let harness = try Harness(items: [item])
        let store = harness.makeStore()
        harness.scheduler.holdsSchedule = true
        let turningOn = Task { try await store.setEnabled(item, true) }
        await wait { harness.scheduler.waitingCount == 1 }
        try await store.setEnabled(item, false)
        harness.scheduler.release()
        try await turningOn.value
        #expect(harness.scheduler.alarms.isEmpty)
        #expect(store.items.map(\.isEnabled) == [false])
    }

    /// 켬 → 끔 → 켬. 첫 등록은 취소하고 두 번째 등록만 남긴다.
    @Test func turnOffThenOnWhileTurningOn() async throws {
        let item = makeItem(isEnabled: false)
        let harness = try Harness(items: [item])
        let store = harness.makeStore()
        harness.scheduler.holdsSchedule = true
        let first = Task { try await store.setEnabled(item, true) }
        await wait { harness.scheduler.waitingCount == 1 }
        try await store.setEnabled(item, false)
        let second = Task { try await store.setEnabled(item, true) }
        await settle()
        #expect(harness.scheduler.waitingCount == 1) // 같은 ID 를 동시에 등록하지 않는다.
        harness.scheduler.release()
        await wait { harness.scheduler.waitingCount == 1 }
        harness.scheduler.release()
        try await first.value
        try await second.value
        #expect(harness.scheduler.scheduled == [item.id, item.id])
        #expect(Set(harness.scheduler.alarms.keys) == [item.id])
        #expect(store.items.map(\.isEnabled) == [true])
    }

    /// 켬 → 끔 → 켬 → 끔
    @Test func lastTurnOffWins() async throws {
        let item = makeItem(isEnabled: false)
        let harness = try Harness(items: [item])
        let store = harness.makeStore()
        harness.scheduler.holdsSchedule = true
        let first = Task { try await store.setEnabled(item, true) }
        await wait { harness.scheduler.waitingCount == 1 }
        try await store.setEnabled(item, false)
        let second = Task { try await store.setEnabled(item, true) }
        await settle()
        try await store.setEnabled(item, false)
        harness.scheduler.release()
        try await first.value
        try await second.value
        #expect(harness.scheduler.alarms.isEmpty)
        #expect(store.items.map(\.isEnabled) == [false])
    }

    /// 등록이 끝난 뒤의 취소까지 실패하면 숨기지 않고 다시 보여 준 뒤, 나중에 지운다.
    @Test func failedCancelAfterInFlightDeleteShowsRowAgain() async throws {
        let item = makeItem(isEnabled: false)
        let harness = try Harness(items: [item])
        let store = await harness.makeObservingStore()
        harness.scheduler.holdsSchedule = true
        let turningOn = Task { try await store.setEnabled(item, true) }
        await wait { harness.scheduler.waitingCount == 1 }
        try store.delete(item)
        harness.scheduler.cancelFails = true
        harness.scheduler.release()
        await #expect(throws: AlarmStore.StoreError.cancelFailed) { try await turningOn.value }
        #expect(store.items.map(\.isEnabled) == [true])
        harness.scheduler.cancelFails = false
        harness.scheduler.send()
        await wait { store.items.isEmpty }
        #expect(harness.scheduler.alarms.isEmpty)
    }

    @Test func deleteWhileUpdatingDeletesReplacement() async throws {
        let item = makeItem("이전")
        let harness = try Harness(items: [item])
        let store = harness.makeStore()
        harness.scheduler.holdsSchedule = true
        let updating = Task { try await store.update(item, with: makeItem("새 값")) }
        await wait { harness.scheduler.waitingCount == 1 }
        try store.delete(item)
        harness.scheduler.release()
        try await updating.value
        #expect(harness.scheduler.alarms.isEmpty)
        #expect(store.items.isEmpty)
    }

    @Test func turnOffWhileUpdatingTurnsOffReplacement() async throws {
        let item = makeItem("이전")
        let harness = try Harness(items: [item])
        let store = harness.makeStore()
        harness.scheduler.holdsSchedule = true
        let updating = Task { try await store.update(item, with: makeItem("새 값")) }
        await wait { harness.scheduler.waitingCount == 1 }
        try await store.setEnabled(item, false)
        harness.scheduler.release()
        try await updating.value
        #expect(harness.scheduler.alarms.isEmpty)
        #expect(store.items.map(\.label) == ["새 값"])
        #expect(store.items.map(\.isEnabled) == [false])
    }

    /// 같은 알람을 겹쳐서 바꾸면 나중 값 하나만 남는다.
    @Test func overlappingUpdatesKeepOnlyNewest() async throws {
        let item = makeItem("이전")
        let harness = try Harness(items: [item])
        let store = harness.makeStore()
        harness.scheduler.holdsSchedule = true
        let first = Task { try await store.update(item, with: makeItem("첫 번째")) }
        await wait { harness.scheduler.waitingCount == 1 }
        let second = Task { try await store.update(item, with: makeItem("두 번째")) }
        await wait { harness.scheduler.waitingCount == 2 }
        harness.scheduler.release()
        harness.scheduler.release()
        try await first.value
        try await second.value
        #expect(store.items.map(\.label) == ["두 번째"])
        #expect(Set(harness.scheduler.alarms.keys) == Set(store.items.map(\.id)))
    }

    /// 앱을 켤 때 빠진 알람을 다시 등록하는 동안, 등록 중인 알람과 차례를 기다리는 알람을 삭제한다.
    @Test func deleteDuringRestore() async throws {
        let items = [makeItem("1"), makeItem("2"), makeItem("3")]
        let harness = try Harness(items: items)
        harness.scheduler.alarms = [:]
        harness.scheduler.holdsSchedule = true
        let store = harness.makeStore()
        store.startObserving()
        await wait { harness.scheduler.waitingCount == 1 }
        for item in items { try store.delete(item) }
        harness.scheduler.release()
        await settle()
        #expect(harness.scheduler.waitingCount == 0)
        #expect(harness.scheduler.scheduled.count == 1)
        #expect(harness.scheduler.alarms.isEmpty)
        #expect(store.items.isEmpty)
    }

    @Test func turnOffDuringRestoreReportsFailedCancel() async throws {
        let item = makeItem()
        let harness = try Harness(items: [item])
        harness.scheduler.alarms = [:]
        harness.scheduler.holdsSchedule = true
        let store = harness.makeStore()
        store.startObserving()
        await wait { harness.scheduler.waitingCount == 1 }
        try await store.setEnabled(item, false)
        #expect(store.items.map(\.isEnabled) == [false])
        harness.scheduler.cancelFails = true
        harness.scheduler.release()
        await wait { store.backgroundCancelFailures == 1 }
        #expect(store.items.map(\.isEnabled) == [true])
    }

    @Test func deleteDuringReplaceSound() async throws {
        let items = [makeItem("1"), makeItem("2")]
        let harness = try Harness(items: items)
        let store = harness.makeStore()
        harness.scheduler.holdsSchedule = true
        let replacing = Task { await store.replaceSound(.bell, with: .systemDefault) }
        await wait { harness.scheduler.waitingCount == 1 }
        for item in items { try store.delete(item) }
        harness.scheduler.release()
        await replacing.value
        #expect(harness.scheduler.alarms.isEmpty)
        #expect(store.items.isEmpty)
    }

    @Test func replaceSoundReregistersSameIDs() async throws {
        let on = makeItem("켜짐"), off = makeItem("꺼짐", isEnabled: false)
        let harness = try Harness(items: [on, off])
        let store = harness.makeStore()
        await store.replaceSound(.bell, with: .systemDefault)
        #expect(harness.scheduler.scheduled == [on.id])
        #expect(Set(harness.scheduler.alarms.keys) == [on.id])
        #expect(store.items.allSatisfy { $0.sound == .systemDefault })
    }

    /// 출근 요일을 바꿔 다시 등록하는 동안 삭제한다.
    @Test func deleteDuringCommuteChange() async throws {
        let items = [makeItem("1", weekdays: [.monday], group: .office), makeItem("2", weekdays: [.monday], group: .office)]
        let harness = try Harness(items: items)
        let store = harness.makeStore()
        harness.scheduler.holdsSchedule = true
        let changing = Task { try await store.setCommuteWeekdays([.tuesday], for: .office) }
        await wait { harness.scheduler.waitingCount == 1 }
        for item in items { try store.delete(item) }
        harness.scheduler.release()
        try await changing.value
        #expect(harness.scheduler.alarms.isEmpty)
        #expect(store.items.isEmpty)
    }

    /// 요일이 없어진 그룹의 알람은 등록 중이어도 끝나는 즉시 취소하고, 켜진 채로 목록에 남긴다.
    @Test func silencingWhileTurningOn() async throws {
        let item = makeItem(weekdays: [.monday], isEnabled: false, group: .office)
        let harness = try Harness(items: [item])
        let store = harness.makeStore()
        harness.scheduler.holdsSchedule = true
        let turningOn = Task { try await store.setEnabled(item, true) }
        await wait { harness.scheduler.waitingCount == 1 }
        try await store.setCommuteWeekdays([], for: .office)
        harness.scheduler.release()
        try await turningOn.value
        #expect(harness.scheduler.alarms.isEmpty)
        #expect(store.items.map(\.isEnabled) == [true])
    }
}

// MARK: - 남은 알람 정리

struct OrphanedAlarmTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func orphans(
        _ state: Alarm.State,
        _ schedule: RegisteredAlarm.Schedule,
        wanted: Bool = false,
        registering: Bool = false,
        ownedIDs: Set<UUID>? = nil
    ) -> Bool {
        let id = UUID()
        return !AlarmStore.orphanedAlarmIDs(
            in: [RegisteredAlarm(id: id, state: state, schedule: schedule)],
            wantedIDs: wanted ? [id] : [],
            registeringIDs: registering ? [id] : [],
            ownedIDs: ownedIDs,
            now: now
        ).isEmpty
    }

    @Test func unknownScheduledAlarmsAreOrphans() {
        #expect(orphans(.scheduled, .repeating))
        #expect(orphans(.scheduled, .fixed(now.addingTimeInterval(60))))
    }

    @Test func wantedAndRegisteringAlarmsAreKept() {
        #expect(!orphans(.scheduled, .repeating, wanted: true))
        #expect(!orphans(.scheduled, .repeating, registering: true))
    }

    /// 요리 타이머는 ID 를 몰라도 어떤 상태든 취소하지 않는다.
    @Test(arguments: [Alarm.State.scheduled, .countdown, .paused, .alerting])
    func timersAreNeverOrphans(state: Alarm.State) {
        #expect(!orphans(state, .timer))
    }

    /// 울리는 중 · 다시 알림 카운트다운 중에는 취소하지 않는다.
    @Test(arguments: [Alarm.State.alerting, .countdown, .paused])
    func activeAlarmsAreNeverOrphans(state: Alarm.State) {
        #expect(!orphans(state, .fixed(now.addingTimeInterval(-1))))
        #expect(!orphans(state, .fixed(now.addingTimeInterval(60))))
        #expect(!orphans(state, .repeating))
    }

    /// 울릴 시점이 됐는데 아직 `scheduled` 로 보이는 순간
    @Test func alarmAboutToAlertIsKept() {
        #expect(!orphans(.scheduled, .fixed(now)))
        #expect(!orphans(.scheduled, .fixed(now.addingTimeInterval(-0.02))))
    }

    @Test func onlyOwnedAlarmsWhenStorageIsUncertain() {
        #expect(!orphans(.scheduled, .repeating, ownedIDs: []))
    }

    @Test func storageTrust() throws {
        let items = try JSONEncoder().encode([makeItem()])
        #expect(AlarmStore.isTrusted(items: items, quickAlarms: nil))
        #expect(AlarmStore.isTrusted(items: nil, quickAlarms: Data("[]".utf8)))
        #expect(!AlarmStore.isTrusted(items: nil, quickAlarms: nil))
        #expect(!AlarmStore.isTrusted(items: Data("x".utf8), quickAlarms: Data("[]".utf8)))
        #expect(!AlarmStore.isTrusted(items: items, quickAlarms: Data("x".utf8)))
    }
}

@MainActor
struct AlarmReconcileTests {
    /// 예전 버전이 남긴 알람 · 꺼 뒀는데 등록된 알람은 켤 때 취소하고, 나머지는 모두 그대로 둔다.
    @Test func launchCancelsOnlyOrphans() async throws {
        let on = makeItem("켜짐"), off = makeItem("꺼짐", isEnabled: false)
        let snoozing = makeItem("다시 알림", weekdays: []), alerting = makeItem("울림", weekdays: [])
        let quick = QuickAlarm(minutes: 5, after: .now)
        let harness = try Harness(items: [on, off, snoozing, alerting], quickAlarms: [quick])
        let past = Date.now.addingTimeInterval(-1)
        harness.scheduler.put(snoozing.id, .countdown, .fixed(past))
        harness.scheduler.put(alerting.id, .alerting, .fixed(past))
        harness.scheduler.put(off.id)
        let orphan = UUID(), quickOrphan = UUID(), timer = UUID(), ringingQuick = UUID()
        harness.scheduler.put(orphan)
        harness.scheduler.put(quickOrphan, .scheduled, .fixed(.now.addingTimeInterval(300)))
        harness.scheduler.put(timer, .countdown, .timer)
        harness.scheduler.put(ringingQuick, .alerting, .fixed(past))

        let store = await harness.makeObservingStore()
        #expect(Set(harness.scheduler.alarms.keys) == [on.id, snoozing.id, alerting.id, quick.id, timer, ringingQuick])
        #expect(harness.scheduler.stopped.isEmpty)
        #expect(store.items.filter(\.isEnabled).count == 3)
        #expect(store.quickAlarms == [quick])
    }

    @Test func updateCancelsOrphan() async throws {
        let harness = try Harness()
        let store = await harness.makeObservingStore()
        harness.scheduler.put(UUID())
        harness.scheduler.send()
        await wait { harness.scheduler.alarms.isEmpty }
        #expect(store.items.isEmpty)
    }

    /// 늦게 도착한 목록에만 있는 알람 때문에 취소하거나, 등록 중인 알람을 취소하지 않는다.
    @Test func updateDuringRegistrationKeepsAlarm() async throws {
        let harness = try Harness()
        let store = await harness.makeObservingStore()
        harness.scheduler.holdsSchedule = true
        let item = makeItem(weekdays: [])
        let adding = Task { try await store.add(item) }
        await wait { harness.scheduler.waitingCount == 1 }
        // AlarmKit 에는 등록됐지만 schedule 은 아직 안 끝난 순간
        harness.scheduler.send([])
        harness.scheduler.send([RegisteredAlarm(id: item.id, state: .scheduled, schedule: .repeating)])
        await settle()
        harness.scheduler.release()
        try await adding.value
        #expect(Set(harness.scheduler.alarms.keys) == [item.id])
        #expect(store.items.map(\.isEnabled) == [true])
    }

    /// 빠른 알람은 울리는 중 · 다시 알림을 기다리는 중에도 목록에 남고, 끄면(AlarmKit 에서 사라지면) 지운다.
    @Test func quickAlarmStaysUntilStopped() async throws {
        let quick = QuickAlarm(fireDate: .now.addingTimeInterval(-1))
        let harness = try Harness(quickAlarms: [quick])
        let store = await harness.makeObservingStore()
        for state in [Alarm.State.alerting, .countdown, .alerting] {
            harness.scheduler.put(quick.id, state, .fixed(quick.fireDate))
            harness.scheduler.send()
            await wait { store.quickAlarmStates[quick.id] == state }
            #expect(store.quickAlarms == [quick])
        }
        #expect(harness.scheduler.stopped.isEmpty)
        harness.scheduler.alarms = [:]
        harness.scheduler.send()
        await wait { store.quickAlarms.isEmpty }
        #expect(store.quickAlarmStates.isEmpty)
        #expect(try harness.savedQuickAlarms().isEmpty)
    }

    /// 앱을 다시 켜도 다시 알림을 기다리는 빠른 알람이 보이고, 지우면 다시 울리지 않는다.
    @Test func snoozingQuickAlarmCanBeDeletedAfterRelaunch() async throws {
        let quick = QuickAlarm(fireDate: .now.addingTimeInterval(-60))
        let harness = try Harness(quickAlarms: [quick])
        harness.scheduler.put(quick.id, .countdown, .fixed(quick.fireDate))
        let store = await harness.makeObservingStore()
        #expect(store.quickAlarms == [quick])
        try store.deleteQuickAlarm(quick)
        #expect(store.quickAlarms.isEmpty)
        #expect(harness.scheduler.alarms.isEmpty)
    }

    /// 저장된 알람이 있는데 해석하지 못하면 모르는 알람을 취소하지 않는다.
    @Test func unreadableStorageCancelsNothing() async throws {
        let harness = try Harness(items: nil)
        harness.defaults.set(Data("깨짐".utf8), forKey: "ringee.alarmItems")
        harness.scheduler.put(UUID())
        _ = await harness.makeObservingStore()
        #expect(harness.scheduler.alarms.count == 1)
    }

    @Test func emptyStorageCancelsNothing() async throws {
        let harness = try Harness(items: nil)
        harness.scheduler.put(UUID())
        _ = await harness.makeObservingStore()
        #expect(harness.scheduler.alarms.count == 1)
    }

    /// 실제 요리 타이머 저장소가 등록한 실행은 서로의 ID 를 몰라도 남는다.
    @Test func cookingRunSurvives() async throws {
        let harness = try Harness()
        let cookingScheduler = FakeCookingTimerScheduler()
        let cooking = CookingTimerStore(defaults: harness.defaults, scheduler: cookingScheduler)
        let run = try #require(try await cooking.start(CookingTimer(minutes: 5)))
        harness.scheduler.put(run.id, .countdown, .timer)
        _ = await harness.makeObservingStore()
        harness.scheduler.send()
        await settle()
        #expect(Set(harness.scheduler.alarms.keys) == [run.id])
    }
}

// MARK: - 늦은 목록 · 빠른 알람

@MainActor
struct AlarmStaleSnapshotTests {
    @Test func staleSnapshotKeepsScheduledAlarms() async throws {
        let oneTime = makeItem(weekdays: [])
        let quick = QuickAlarm(minutes: 5, after: .now)
        let harness = try Harness(items: [oneTime], quickAlarms: [quick])
        let store = await harness.makeObservingStore()
        harness.scheduler.send([])
        await settle()
        #expect(store.quickAlarms == [quick])
        #expect(store.items.map(\.isEnabled) == [true])
        #expect(harness.scheduler.alarms.count == 2)
    }

    /// AlarmKit 이 잠깐 빈 목록을 주더라도, 다시 보이면 취소하지 않고 되돌린다.
    @Test func reappearingAlarmsAreRestoredNotCancelled() async throws {
        let oneTime = makeItem(weekdays: [])
        let quick = QuickAlarm(minutes: 5, after: .now)
        let harness = try Harness(items: [oneTime], quickAlarms: [quick])
        let alarms = harness.scheduler.alarms
        harness.scheduler.alarms = [:]
        let store = await harness.makeObservingStore()
        #expect(store.quickAlarms.isEmpty)
        #expect(store.items.map(\.isEnabled) == [false])
        harness.scheduler.alarms = alarms
        harness.scheduler.send()
        await wait { store.quickAlarms == [quick] }
        #expect(store.items.map(\.isEnabled) == [true])
        #expect(harness.scheduler.alarms.count == 2)
        #expect(try harness.savedQuickAlarms() == [quick])
    }

    @Test func pastButStillScheduledQuickAlarmIsNotFinished() {
        let alarm = QuickAlarm(fireDate: .now.addingTimeInterval(-0.02))
        func finished(_ states: [UUID: Alarm.State]) -> Set<UUID> {
            AlarmStore.finishedQuickAlarmIDs(in: [alarm], states: states, unconfirmedIDs: [], now: .now)
        }
        #expect(finished([alarm.id: .scheduled]).isEmpty)
        #expect(finished([alarm.id: .alerting]).isEmpty)
        #expect(finished([:]) == [alarm.id])
    }

    /// 등록은 됐지만 목록에 넣기 전에 앱이 꺼져도 다음 실행 때 보인다.
    @Test func quickAlarmIsSavedBeforeScheduling() async throws {
        let harness = try Harness()
        let store = harness.makeStore()
        harness.scheduler.holdsSchedule = true
        let adding = Task { try await store.addQuickAlarm(minutes: 5) }
        await wait { harness.scheduler.waitingCount == 1 }
        let saved = try #require(try harness.savedQuickAlarms().first)
        #expect(store.quickAlarms.isEmpty)
        harness.scheduler.put(saved.id, .scheduled, .fixed(saved.fireDate))
        #expect(harness.makeStore().quickAlarms == [saved])

        harness.scheduler.alarms = [:]
        harness.scheduler.release()
        #expect(try await adding.value == saved)
        #expect(try harness.savedQuickAlarms() == [saved])
    }

    /// 등록이 끝난 뒤 목록에 넣기 전에 정리가 끼어들어도 방금 등록한 알람을 남은 알람으로 보지 않는다.
    @Test func reconcileRightAfterSchedulingKeepsQuickAlarm() async throws {
        let harness = try Harness()
        let store = await harness.makeObservingStore()
        harness.scheduler.onScheduled = {
            Task { @MainActor in
                for _ in 0..<20 {
                    store.refresh()
                    await Task.yield()
                }
            }
        }

        let alarm = try #require(try await store.addQuickAlarm(minutes: 5))
        await settle()

        #expect(harness.scheduler.alarms[alarm.id] != nil)
        #expect(store.quickAlarms.map(\.id) == [alarm.id])
    }

    @Test func failedQuickAlarmIsNotSaved() async throws {
        let harness = try Harness()
        let store = harness.makeStore()
        harness.scheduler.scheduleError = FakeAlarmScheduler.Failure()
        let tap = Date.now
        await #expect(throws: FakeAlarmScheduler.Failure.self) { try await store.addQuickAlarm(minutes: 5, at: tap) }
        #expect(store.quickAlarms.isEmpty)
        #expect(try harness.savedQuickAlarms().isEmpty)
        // 실패한 뒤에는 바로 다시 눌러도 등록한다.
        harness.scheduler.scheduleError = nil
        #expect(try await store.addQuickAlarm(minutes: 5, at: tap.addingTimeInterval(0.5)) != nil)
    }
}

@MainActor
struct QuickAlarmDoubleTapTests {
    @Test func sameButtonWithinOneSecondRegistersOnce() async throws {
        let harness = try Harness()
        let store = harness.makeStore()
        let tap = Date.now
        // 첫 등록이 끝나기 전에 다시 눌러도 하나만 등록한다.
        harness.scheduler.holdsSchedule = true
        let first = Task { try await store.addQuickAlarm(minutes: 5, at: tap) }
        await wait { harness.scheduler.waitingCount == 1 }
        #expect(try await store.addQuickAlarm(minutes: 5, at: tap.addingTimeInterval(0.2)) == nil)
        harness.scheduler.release()
        #expect(try await first.value != nil)
        harness.scheduler.holdsSchedule = false
        #expect(try await store.addQuickAlarm(minutes: 5, at: tap.addingTimeInterval(0.999)) == nil)
        #expect(store.quickAlarms.count == 1)

        // 다른 버튼은 상관없고, 1초가 지나면 같은 버튼도 하나 더 등록한다.
        #expect(try await store.addQuickAlarm(minutes: 10, at: tap.addingTimeInterval(0.3)) != nil)
        #expect(try await store.addQuickAlarm(minutes: 5, at: tap.addingTimeInterval(1)) != nil)
        #expect(store.quickAlarms.count == 3)
        #expect(harness.scheduler.alarms.count == 3)
    }

    @Test func clockMovedBackIsNewTap() {
        #expect(!QuickAlarm.isRepeatedTap(at: .now, last: .now.addingTimeInterval(60)))
    }
}

// MARK: - 빠른 알람 사운드 교체 (#73)

/// 내 사운드를 지우면 그 사운드를 쓰던 빠른 알람을 새 ID 로 등록하고 기존 알람을 취소한다.
@MainActor
struct QuickAlarmSoundReplacementTests {
    private let custom = AlarmSound.custom(UUID())

    @Test func registersReplacementThenCancelsOld() async throws {
        let quick = QuickAlarm(minutes: 10, after: .now, sound: custom)
        let bell = QuickAlarm(minutes: 20, after: .now, sound: .bell)
        let harness = try Harness(quickAlarms: [quick, bell])
        let store = await harness.makeObservingStore()
        await store.replaceSound(custom, with: .systemDefault)
        #expect(store.quickAlarms.map(\.sound) == [.systemDefault, .bell])
        #expect(store.quickAlarms.map(\.fireDate) == [quick.fireDate, bell.fireDate])
        #expect(store.quickAlarms.last == bell)
        #expect(!harness.scheduler.alarms.keys.contains(quick.id))
        #expect(Set(harness.scheduler.alarms.keys) == Set(store.quickAlarms.map(\.id)))
        #expect(try harness.savedQuickAlarms() == store.quickAlarms)
    }

    /// 등록 직후 정리가 끼어들어도 새 알람을 남은 알람으로 취소하지 않는다.
    @Test func reconcileDuringReplacementKeepsNewAlarm() async throws {
        let quick = QuickAlarm(minutes: 10, after: .now, sound: custom)
        let harness = try Harness(quickAlarms: [quick])
        let store = await harness.makeObservingStore()
        harness.scheduler.onScheduled = {
            // 실제 등록처럼 울릴 시점이 정해진 알람으로 바꾼다.
            for id in harness.scheduler.scheduled { harness.scheduler.put(id, .scheduled, .fixed(quick.fireDate)) }
            Task { @MainActor in store.refresh() }
        }
        await store.replaceSound(custom, with: .systemDefault)
        await settle()
        #expect(store.quickAlarms.count == 1)
        #expect(Set(harness.scheduler.alarms.keys) == Set(store.quickAlarms.map(\.id)))
    }

    @Test func deletingDuringReplacementLeavesNothing() async throws {
        let quick = QuickAlarm(minutes: 10, after: .now, sound: custom)
        let harness = try Harness(quickAlarms: [quick])
        let store = await harness.makeObservingStore()
        harness.scheduler.holdsSchedule = true
        let replacing = Task { await store.replaceSound(custom, with: .systemDefault) }
        await wait { harness.scheduler.waitingCount == 1 }
        try store.deleteQuickAlarm(try #require(store.quickAlarms.first))
        harness.scheduler.release()
        await replacing.value
        #expect(harness.scheduler.scheduled.count == 1)
        #expect(harness.scheduler.alarms.isEmpty)
        #expect(store.quickAlarms.isEmpty)
        #expect(try harness.savedQuickAlarms().isEmpty)
    }

    /// 지운 뒤 새로 등록된 쪽을 취소하지 못하면 다시 보여 주고 나중에 취소한다.
    @Test func failedCancelOfNewAlarmIsShownThenRetried() async throws {
        let quick = QuickAlarm(minutes: 10, after: .now, sound: custom)
        let harness = try Harness(quickAlarms: [quick])
        let store = await harness.makeObservingStore()
        harness.scheduler.holdsSchedule = true
        let replacing = Task { await store.replaceSound(custom, with: .systemDefault) }
        await wait { harness.scheduler.waitingCount == 1 }
        try store.deleteQuickAlarm(try #require(store.quickAlarms.first))
        harness.scheduler.cancelFails = true
        harness.scheduler.release()
        await replacing.value
        #expect(store.quickAlarms.map(\.id) == harness.scheduler.scheduled)
        #expect(store.backgroundCancelFailures == 1)
        harness.scheduler.cancelFails = false
        harness.scheduler.send()
        await wait { store.quickAlarms.isEmpty }
        #expect(harness.scheduler.alarms.isEmpty)
    }

    @Test func failedCancelOfOldAlarmIsRetried() async throws {
        let quick = QuickAlarm(minutes: 10, after: .now, sound: custom)
        let harness = try Harness(quickAlarms: [quick])
        let store = await harness.makeObservingStore()
        harness.scheduler.cancelFails = true
        await store.replaceSound(custom, with: .systemDefault)
        #expect(store.backgroundCancelFailures == 1)
        #expect(harness.scheduler.alarms.count == 2)
        harness.scheduler.cancelFails = false
        harness.scheduler.send()
        await wait { harness.scheduler.alarms.count == 1 }
        #expect(store.quickAlarms.map(\.id) == Array(harness.scheduler.alarms.keys))
        #expect(store.quickAlarms.count == 1)
    }

    /// 등록하지 못하면 기존 알람이 그대로 울린다.
    @Test func failedRegistrationKeepsOldAlarm() async throws {
        let quick = QuickAlarm(minutes: 10, after: .now, sound: custom)
        let harness = try Harness(quickAlarms: [quick])
        let store = await harness.makeObservingStore()
        harness.scheduler.scheduleError = FakeAlarmScheduler.Failure()
        await store.replaceSound(custom, with: .systemDefault)
        #expect(Array(harness.scheduler.alarms.keys) == [quick.id])
        #expect(store.quickAlarms.map(\.id) == [quick.id])
        #expect(store.quickAlarms.map(\.sound) == [.systemDefault])
    }
}

// MARK: - 쉬는 날 (#82)

/// 오늘보다 뒤에 처음 오는 `weekday`
private func upcoming(_ weekday: AlarmWeekday, after days: Int = 1) -> CalendarDay {
    var day = CalendarDay(.now).adding(days: days)
    while day.weekday() != weekday { day = day.adding(days: 1) }
    return day
}

@MainActor
struct DayOffStoreTests {
    private func fixed(_ harness: Harness) -> [Date] {
        harness.scheduler.alarms.values.compactMap { if case .fixed(let date) = $0.schedule { date } else { nil } }.sorted()
    }

    private func commuteItem(_ label: String = "출근", _ days: Set<AlarmWeekday> = [.monday, .wednesday]) -> AlarmItem {
        makeItem(label, weekdays: days, group: .office)
    }

    /// 쉬는 날이 걸린 요일은 매주 반복에서 빠지고, 그 요일의 다른 날짜는 고정 알람이 잇는다.
    @Test func dayOffMovesWeekdayToBridges() async throws {
        let item = commuteItem()
        let harness = try Harness(items: [item])
        let store = await harness.makeObservingStore()
        let off = upcoming(.wednesday)
        try await store.setDaysOff([off])
        #expect(harness.scheduler.alarms[item.id]?.weekdays == [.monday])
        let dates = fixed(harness)
        #expect(dates.count == DayOffPlan.bridgeWeeks)
        #expect(!dates.contains(off.date(hour: 7)))
        #expect(dates.first == off.adding(days: 7).date(hour: 7))
        #expect(store.items == [item])
        #expect(store.bridgeWarningDates == [dates.last])
    }

    @Test func generalAlarmIgnoresDaysOff() async throws {
        let item = makeItem(weekdays: [.monday, .wednesday])
        let harness = try Harness(items: [item])
        let store = await harness.makeObservingStore()
        try await store.setDaysOff([upcoming(.wednesday)])
        #expect(fixed(harness).isEmpty)
        #expect(harness.scheduler.scheduled.isEmpty)
    }

    @Test func removingDayOffRestoresWeekly() async throws {
        let item = commuteItem()
        let harness = try Harness(items: [item])
        let store = await harness.makeObservingStore()
        try await store.setDaysOff([upcoming(.wednesday)])
        try await store.setDaysOff([])
        #expect(harness.scheduler.alarms[item.id]?.weekdays == [.monday, .wednesday])
        #expect(Set(harness.scheduler.alarms.keys) == [item.id])
    }

    /// 모든 요일이 쉬는 날이면 매주 반복은 등록하지 않는다.
    @Test func allWeekdaysOff() async throws {
        let item = commuteItem("출근", [.wednesday])
        let harness = try Harness(items: [item])
        let store = await harness.makeObservingStore()
        try await store.setDaysOff([upcoming(.wednesday)])
        #expect(harness.scheduler.alarms[item.id] == nil)
        #expect(fixed(harness).count == DayOffPlan.bridgeWeeks)
        // 다시 앱을 켜도 매주 반복을 되살리지 않는다.
        _ = await harness.makeObservingStore()
        #expect(harness.scheduler.alarms[item.id] == nil)
        #expect(fixed(harness).count == DayOffPlan.bridgeWeeks)
    }

    /// 쉬는 날이 지난 뒤 앱이 실행되면 매주 반복으로 돌아가고 남은 다리 알람은 취소한다.
    @Test func restoresAfterDayOffPasses() async throws {
        let item = commuteItem()
        let harness = try Harness(items: [item])
        let store = await harness.makeObservingStore()
        let off = upcoming(.wednesday)
        try await store.setDaysOff([off])
        let later = off.adding(days: 1).date(hour: 12)
        let relaunched = harness.makeStore(now: { later })
        relaunched.startObserving()
        await wait { harness.scheduler.alarms[item.id]?.weekdays == [.monday, .wednesday] }
        await wait { fixed(harness).allSatisfy { $0 <= later } }
        #expect(relaunched.daysOff.isEmpty)
    }

    @Test func deleteAndDisableCancelBridges() async throws {
        let deleted = commuteItem("삭제"), disabled = commuteItem("끄기")
        let harness = try Harness(items: [deleted, disabled])
        let store = await harness.makeObservingStore()
        try await store.setDaysOff([upcoming(.wednesday)])
        #expect(fixed(harness).count == 2 * DayOffPlan.bridgeWeeks)
        try store.delete(deleted)
        try await store.setEnabled(disabled, false)
        #expect(harness.scheduler.alarms.isEmpty)
        try await store.setEnabled(disabled, true)
        #expect(harness.scheduler.alarms[disabled.id]?.weekdays == [.monday])
        #expect(fixed(harness).count == DayOffPlan.bridgeWeeks)
    }

    /// 다리 알람을 취소하지 못하면 행이 남고, 나중에 다시 취소한다.
    @Test func failedBridgeCancelKeepsRow() async throws {
        let item = commuteItem()
        let harness = try Harness(items: [item])
        let store = await harness.makeObservingStore()
        try await store.setDaysOff([upcoming(.wednesday)])
        harness.scheduler.cancelFails = true
        #expect(throws: AlarmStore.StoreError.cancelFailed) { try store.delete(item) }
        #expect(store.items == [item])
        harness.scheduler.cancelFails = false
        harness.scheduler.send()
        await wait { store.items.isEmpty }
        #expect(harness.scheduler.alarms.isEmpty)
    }

    /// 다리 알람을 다 등록하지 못하면 매주 반복을 건드리지 않고(그날 울릴 수 있다), 넣은 것은 되돌린다.
    @Test func bridgeFailureLeavesWeeklyUntouched() async throws {
        let item = commuteItem()
        let harness = try Harness(items: [item])
        let store = await harness.makeObservingStore()
        harness.scheduler.failsFixedAfter = 2
        await #expect(throws: FakeAlarmScheduler.Failure.self) { try await store.setDaysOff([upcoming(.wednesday)]) }
        #expect(Set(harness.scheduler.alarms.keys) == [item.id])
        #expect(harness.scheduler.alarms[item.id]?.weekdays == nil) // 다시 등록하지 않았다
        // 다음에 다시 맞출 때 성공한다.
        harness.scheduler.failsFixedAfter = nil
        store.refresh()
        await wait { harness.scheduler.alarms[item.id]?.weekdays == [.monday] }
        #expect(fixed(harness).count == DayOffPlan.bridgeWeeks)
    }

    /// 다시 켠 앱의 정리가 다리 알람을 남은 알람으로 취소하지 않는다.
    @Test func relaunchKeepsBridges() async throws {
        let item = commuteItem()
        let harness = try Harness(items: [item])
        let store = await harness.makeObservingStore()
        try await store.setDaysOff([upcoming(.wednesday)])
        let before = harness.scheduler.alarms
        let count = harness.scheduler.scheduled.count
        let relaunched = await harness.makeObservingStore()
        harness.scheduler.send()
        await settle()
        #expect(harness.scheduler.alarms == before)
        #expect(harness.scheduler.scheduled.count == count)
        #expect(relaunched.daysOff == store.daysOff)
    }

    @Test func replaceSoundReregistersBridges() async throws {
        let item = commuteItem()
        let harness = try Harness(items: [item])
        let store = await harness.makeObservingStore()
        try await store.setDaysOff([upcoming(.wednesday)])
        let before = Set(harness.scheduler.alarms.keys)
        let dates = fixed(harness)
        await store.replaceSound(.bell, with: .systemDefault)
        #expect(fixed(harness) == dates)
        #expect(Set(harness.scheduler.alarms.keys).intersection(before) == [item.id])
        #expect(harness.scheduler.alarms[item.id]?.weekdays == [.monday])
    }

    @Test func deleteWhileRegisteringBridges() async throws {
        let item = commuteItem()
        let harness = try Harness(items: [item])
        let store = await harness.makeObservingStore()
        harness.scheduler.holdsSchedule = true
        let saving = Task { try? await store.setDaysOff([upcoming(.wednesday)]) }
        await wait { harness.scheduler.waitingCount == 1 }
        try store.delete(item)
        harness.scheduler.holdsSchedule = false
        harness.scheduler.release()
        await saving.value
        await settle()
        #expect(harness.scheduler.alarms.isEmpty)
        #expect(store.items.isEmpty)
    }

    /// 편집하면 새 알람이 다리 알람까지 새로 갖고, 기존 것은 모두 취소된다.
    @Test func editMovesBridgesToNewAlarm() async throws {
        let item = commuteItem()
        let harness = try Harness(items: [item])
        let store = await harness.makeObservingStore()
        try await store.setDaysOff([upcoming(.wednesday)])
        var edited = item
        edited.hour = 8
        try await store.update(item, with: edited)
        let id = try #require(store.items.first?.id)
        #expect(id != item.id)
        #expect(harness.scheduler.alarms[item.id] == nil)
        #expect(harness.scheduler.alarms[id]?.weekdays == [.monday])
        let dates = fixed(harness)
        #expect(dates.count == DayOffPlan.bridgeWeeks)
        #expect(dates.allSatisfy { Calendar.current.component(.hour, from: $0) == 8 })
    }

    /// 새로 추가한 출근 알람에도 이미 지정한 쉬는 날이 반영된다.
    @Test func newAlarmFollowsDaysOff() async throws {
        let existing = commuteItem()
        let harness = try Harness(items: [existing])
        let store = await harness.makeObservingStore()
        try await store.setDaysOff([upcoming(.wednesday)])
        let added = makeItem("추가", weekdays: [.monday, .wednesday], group: .office)
        try await store.add(added)
        #expect(harness.scheduler.alarms[added.id]?.weekdays == [.monday])
        #expect(fixed(harness).count == 2 * DayOffPlan.bridgeWeeks)
    }

    // MARK: 울리는 중 · 다시 알림 대기 중

    /// 다시 알림을 기다리는 다리 알람은 앱을 다시 켜도 놓치지 않아, 알람을 지우면 더 울리지 않는다.
    @Test func deletingAlarmStopsSnoozingBridge() async throws {
        let item = commuteItem()
        let harness = try Harness(items: [item])
        let store = await harness.makeObservingStore()
        let off = upcoming(.wednesday)
        try await store.setDaysOff([off])
        let date = off.adding(days: 7).date(hour: 7)
        let bridge = try #require(harness.scheduler.alarms.values.first { $0.schedule == .fixed(date) })
        harness.scheduler.put(bridge.id, .countdown, .fixed(date))
        let relaunched = harness.makeStore(now: { date.addingTimeInterval(120) })
        relaunched.startObserving()
        await wait { harness.scheduler.alarms[item.id]?.weekdays == [.monday, .wednesday] }
        await settle()
        #expect(harness.scheduler.alarms[bridge.id]?.state == .countdown)
        try relaunched.delete(item)
        #expect(harness.scheduler.alarms.isEmpty)
    }

    /// 매주 반복이 다시 알림을 기다리는 동안 쉬는 날을 지정하면 바로 반영하지 못했다고 알리고, 끝나면 반영한다.
    @Test func dayOffIsAppliedAfterSnoozeEnds() async throws {
        let item = commuteItem()
        let harness = try Harness(items: [item])
        let store = await harness.makeObservingStore()
        harness.scheduler.put(item.id, .countdown)
        await #expect(throws: AlarmStore.StoreError.alarmActive) { try await store.setDaysOff([upcoming(.wednesday)]) }
        #expect(harness.scheduler.alarms[item.id]?.state == .countdown)
        harness.scheduler.put(item.id)
        harness.scheduler.send()
        await wait { harness.scheduler.alarms[item.id]?.weekdays == [.monday] }
        #expect(fixed(harness).count == DayOffPlan.bridgeWeeks)
    }

    /// 매주 반복을 되돌리지 못하는 동안에는 그 요일을 잇는 다리 알람을 취소하지 않는다.
    @Test func bridgesStayUntilWeeklyIsRestored() async throws {
        let item = commuteItem()
        let harness = try Harness(items: [item])
        let store = await harness.makeObservingStore()
        try await store.setDaysOff([upcoming(.wednesday)])
        harness.scheduler.alarms[item.id]?.state = .countdown
        try? await store.setDaysOff([])
        #expect(fixed(harness).count == DayOffPlan.bridgeWeeks)
        harness.scheduler.alarms[item.id]?.state = .scheduled
        harness.scheduler.send()
        await wait { harness.scheduler.alarms[item.id]?.weekdays == [.monday, .wednesday] }
        await wait { fixed(harness).isEmpty }
    }

    /// 앱을 켤 때 등록을 맞추느라 다시 알림을 취소하지 않는다.
    @Test func launchKeepsSnoozingWeekly() async throws {
        let item = commuteItem()
        let harness = try Harness(items: [item])
        let store = await harness.makeObservingStore()
        let off = upcoming(.wednesday)
        try await store.setDaysOff([off])
        harness.scheduler.alarms[item.id]?.state = .countdown
        let relaunched = harness.makeStore(now: { off.adding(days: 1).date(hour: 12) })
        relaunched.startObserving()
        await wait { harness.scheduler.isObserved }
        await settle()
        #expect(harness.scheduler.alarms[item.id]?.state == .countdown)
        #expect(!fixed(harness).isEmpty)
    }

    /// 매주 반복 없이 다리 알람만 있는 알람도 사운드를 바꾼다.
    @Test func replaceSoundWithBridgesOnly() async throws {
        let item = commuteItem("출근", [.wednesday])
        let harness = try Harness(items: [item])
        let store = await harness.makeObservingStore()
        try await store.setDaysOff([upcoming(.wednesday)])
        let before = Set(harness.scheduler.alarms.keys), dates = fixed(harness)
        await store.replaceSound(.bell, with: .systemDefault)
        #expect(fixed(harness) == dates)
        #expect(Set(harness.scheduler.alarms.keys).isDisjoint(with: before))
    }
}
