import AlarmKit
import Foundation
import Testing
@testable import Ringee

struct CookingTimerRunTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1_000_000)

    @Test func startsRunningWithEndDate() {
        let timer = CookingTimer(label: "너구리", minutes: 5, sound: .bell)
        let run = CookingTimerRun(timer: timer, startedAt: start)
        #expect(run.timerID == timer.id)
        #expect(run.id != timer.id)
        #expect(run.label == "너구리")
        #expect(run.sound == .bell)
        #expect(run.state == .running(endDate: start.addingTimeInterval(300)))
        #expect(run.compactDurationText == "5분")
    }

    @Test func labelFallsBackToDuration() {
        let run = CookingTimerRun(timer: CookingTimer(minutes: 3, seconds: 30), startedAt: start)
        #expect(run.label == "3분 30초")
        #expect(run.compactDurationText == "3분30초")
    }

    @Test func remainingWhileRunning() {
        let run = CookingTimerRun(timer: CookingTimer(minutes: 5), startedAt: start)
        #expect(run.remaining(at: start) == 300)
        #expect(run.remainingSeconds(at: start) == 300)
        #expect(run.remaining(at: start.addingTimeInterval(60)) == 240)
        // 0.5초 지나도 올림해 "5:00" 으로 보인다.
        #expect(run.remainingSeconds(at: start.addingTimeInterval(0.5)) == 300)
        #expect(run.progress(at: start.addingTimeInterval(150)) == 0.5)
        // 끝난 뒤에는 0 에서 멈춘다.
        #expect(run.remaining(at: start.addingTimeInterval(1_000)) == 0)
        #expect(run.progress(at: start.addingTimeInterval(1_000)) == 1)
        // 시작 전 시각을 넣어도 전체 시간을 넘지 않는다.
        #expect(run.remaining(at: start.addingTimeInterval(-10)) == 300)
    }

    @Test func pauseFreezesRemaining() {
        var run = CookingTimerRun(timer: CookingTimer(minutes: 5), startedAt: start)
        run.pause(at: start.addingTimeInterval(100))
        #expect(run.isPaused)
        #expect(run.state == .paused(remaining: 200))
        #expect(run.remaining(at: start.addingTimeInterval(1_000)) == 200)
        #expect(run.runningInterval == nil)

        // 이미 일시정지면 다시 눌러도 그대로
        run.pause(at: start.addingTimeInterval(500))
        #expect(run.state == .paused(remaining: 200))
    }

    @Test func resumeContinuesFromRemaining() {
        var run = CookingTimerRun(timer: CookingTimer(minutes: 5), startedAt: start)
        run.pause(at: start.addingTimeInterval(100))
        let resumedAt = start.addingTimeInterval(400)
        run.resume(at: resumedAt)
        #expect(run.state == .running(endDate: resumedAt.addingTimeInterval(200)))
        #expect(run.remaining(at: resumedAt.addingTimeInterval(50)) == 150)
        // 진행 바 구간은 일시정지한 시간을 뺀 전체 시간과 같다.
        #expect(run.runningInterval == resumedAt.addingTimeInterval(-100)...resumedAt.addingTimeInterval(200))

        // 카운트다운 중에 resume 은 아무 일도 하지 않는다.
        let before = run.state
        run.resume(at: resumedAt.addingTimeInterval(10))
        #expect(run.state == before)
    }

    @Test func alertingIsZero() {
        var run = CookingTimerRun(timer: CookingTimer(minutes: 1), startedAt: start)
        run.state = .alerting
        #expect(run.isAlerting)
        #expect(run.remaining(at: start) == 0)
        #expect(run.progress(at: start) == 1)
        run.pause(at: start)
        #expect(run.isAlerting)
    }

    @Test func sortedByStart() {
        let timer = CookingTimer(minutes: 1)
        let a = CookingTimerRun(timer: timer, startedAt: start.addingTimeInterval(20))
        let b = CookingTimerRun(timer: timer, startedAt: start)
        let c = CookingTimerRun(timer: timer, startedAt: start.addingTimeInterval(10))
        #expect([a, b, c].sortedByStart().map(\.id) == [b.id, c.id, a.id])
    }

    @Test func codableRoundTrip() throws {
        var run = CookingTimerRun(timer: CookingTimer(label: "달걀", minutes: 7, sound: .chime), startedAt: start)
        let decodedRunning = try JSONDecoder().decode(CookingTimerRun.self, from: JSONEncoder().encode(run))
        #expect(decodedRunning == run)
        run.pause(at: start.addingTimeInterval(30))
        let decodedPaused = try JSONDecoder().decode(CookingTimerRun.self, from: JSONEncoder().encode(run))
        #expect(decodedPaused == run)
    }
}

/// AlarmKit 대신 호출만 기록하는 가짜 스케줄러
@MainActor
final class FakeCookingTimerScheduler: CookingTimerScheduling {
    var scheduled: [CookingTimerRun] = []
    var paused: [UUID] = []
    var resumed: [UUID] = []
    var stopped: [UUID] = []
    var states: [UUID: Alarm.State]?
    var scheduleError: (any Error)?

    func schedule(_ run: CookingTimerRun) async throws {
        if let scheduleError { throw scheduleError }
        scheduled.append(run)
    }

    func pause(id: UUID) throws { paused.append(id) }
    func resume(id: UUID) throws { resumed.append(id) }
    func stop(id: UUID) { stopped.append(id) }
    func currentStates() -> [UUID: Alarm.State]? { states }
    func stateUpdates() -> AsyncStream<[UUID: Alarm.State]> { AsyncStream { $0.finish() } }
}

@MainActor
struct CookingTimerStoreRunTests {
    private struct ScheduleFailure: Error {}

    private func makeDefaults() -> UserDefaults {
        let suite = "ringee.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private let start = Date(timeIntervalSinceReferenceDate: 1_000_000)

    @Test func startSchedulesAndOrdersByStart() async throws {
        let scheduler = FakeCookingTimerScheduler()
        let store = CookingTimerStore(defaults: makeDefaults(), scheduler: scheduler)
        let ramen = CookingTimer(label: "너구리", minutes: 5)
        let egg = CookingTimer(label: "달걀", minutes: 7)

        let second = try #require(try await store.start(ramen, at: start.addingTimeInterval(5)))
        let first = try #require(try await store.start(egg, at: start))

        #expect(store.runs.map(\.id) == [first.id, second.id])
        #expect(scheduler.scheduled.map(\.id) == [second.id, first.id])
    }

    @Test func sameTimerRunsTwiceSeparately() async throws {
        let scheduler = FakeCookingTimerScheduler()
        let store = CookingTimerStore(defaults: makeDefaults(), scheduler: scheduler)
        let ramen = CookingTimer(label: "너구리", minutes: 5)

        let a = try #require(try await store.start(ramen, at: start))
        let b = try #require(try await store.start(ramen, at: start.addingTimeInterval(1)))
        #expect(a.id != b.id)
        #expect(store.runs.count == 2)

        try store.pause(a.id, at: start.addingTimeInterval(60))
        #expect(store.run(id: a.id)?.isPaused == true)
        #expect(store.run(id: b.id)?.isPaused == false)

        store.stop(b.id)
        #expect(store.runs.map(\.id) == [a.id])
        #expect(scheduler.stopped == [b.id])
    }

    @Test func invalidTimerDoesNotStart() async throws {
        let scheduler = FakeCookingTimerScheduler()
        let store = CookingTimerStore(defaults: makeDefaults(), scheduler: scheduler)
        let run = try await store.start(CookingTimer(durationSeconds: 0))
        #expect(run == nil)
        #expect(store.runs.isEmpty)
        #expect(scheduler.scheduled.isEmpty)
    }

    @Test func failedScheduleAddsNothing() async {
        let scheduler = FakeCookingTimerScheduler()
        scheduler.scheduleError = ScheduleFailure()
        let store = CookingTimerStore(defaults: makeDefaults(), scheduler: scheduler)
        await #expect(throws: ScheduleFailure.self) {
            try await store.start(CookingTimer(minutes: 1))
        }
        #expect(store.runs.isEmpty)
    }

    @Test func pauseAndResumeCallScheduler() async throws {
        let scheduler = FakeCookingTimerScheduler()
        let store = CookingTimerStore(defaults: makeDefaults(), scheduler: scheduler)
        let run = try #require(try await store.start(CookingTimer(minutes: 5), at: start))

        try store.pause(run.id, at: start.addingTimeInterval(100))
        #expect(store.run(id: run.id)?.state == .paused(remaining: 200))
        // 이미 일시정지면 스케줄러를 다시 부르지 않는다.
        try store.pause(run.id, at: start.addingTimeInterval(150))
        #expect(scheduler.paused == [run.id])

        try store.resume(run.id, at: start.addingTimeInterval(300))
        #expect(store.run(id: run.id)?.state == .running(endDate: start.addingTimeInterval(500)))
        #expect(scheduler.resumed == [run.id])
    }

    @Test func stopRunsOfTimerStopsOnlyThatTimer() async throws {
        let scheduler = FakeCookingTimerScheduler()
        let store = CookingTimerStore(defaults: makeDefaults(), scheduler: scheduler)
        let ramen = CookingTimer(label: "너구리", minutes: 5)
        let egg = CookingTimer(label: "달걀", minutes: 7)
        let r1 = try #require(try await store.start(ramen, at: start))
        let e1 = try #require(try await store.start(egg, at: start.addingTimeInterval(1)))
        let r2 = try #require(try await store.start(ramen, at: start.addingTimeInterval(2)))

        store.stopRuns(of: ramen.id)
        #expect(store.runs.map(\.id) == [e1.id])
        #expect(Set(scheduler.stopped) == [r1.id, r2.id])
    }

    @Test func deletingTimerStopsItsRuns() async throws {
        let scheduler = FakeCookingTimerScheduler()
        let store = CookingTimerStore(defaults: makeDefaults(), scheduler: scheduler)
        let ramen = CookingTimer(label: "너구리", minutes: 5)
        let egg = CookingTimer(label: "달걀", minutes: 7)
        store.add(ramen)
        store.add(egg)
        let r = try #require(try await store.start(ramen))
        let e = try #require(try await store.start(egg))

        store.delete(id: ramen.id)
        #expect(store.runs.map(\.id) == [e.id])

        store.delete(atOffsets: IndexSet(integer: 0))
        #expect(store.runs.isEmpty)
        #expect(Set(scheduler.stopped) == [r.id, e.id])
    }

    @Test func applyAlarmStatesSyncsWithSystem() async throws {
        let scheduler = FakeCookingTimerScheduler()
        let store = CookingTimerStore(defaults: makeDefaults(), scheduler: scheduler)
        let timer = CookingTimer(minutes: 5)
        let a = try #require(try await store.start(timer, at: start))
        let b = try #require(try await store.start(timer, at: start.addingTimeInterval(1)))
        let c = try #require(try await store.start(timer, at: start.addingTimeInterval(2)))
        let otherAlarm = UUID()

        // 알람 탭의 알람 ID 는 무시하고, Live Activity 에서 일시정지 · 0 도달을 반영한다.
        store.applyAlarmStates(
            [a.id: .countdown, b.id: .paused, c.id: .alerting, otherAlarm: .scheduled],
            at: start.addingTimeInterval(101)
        )
        #expect(store.runs.count == 3)
        #expect(store.run(id: a.id)?.state == a.state)
        #expect(store.run(id: b.id)?.state == .paused(remaining: 200))
        #expect(store.run(id: c.id)?.isAlerting == true)

        // Live Activity 에서 재개
        store.applyAlarmStates([a.id: .countdown, b.id: .countdown, c.id: .alerting], at: start.addingTimeInterval(201))
        #expect(store.run(id: b.id)?.state == .running(endDate: start.addingTimeInterval(401)))

        // 울린 c 를 끄면 시스템 목록에서 사라져 제거된다.
        store.applyAlarmStates([a.id: .countdown, b.id: .countdown, otherAlarm: .scheduled])
        #expect(store.runs.map(\.id) == [a.id, b.id])
        #expect(scheduler.stopped.isEmpty)
    }

    @Test func staleStatesDoNotDropJustStartedRun() async throws {
        let store = CookingTimerStore(defaults: makeDefaults(), scheduler: FakeCookingTimerScheduler())
        let run = try #require(try await store.start(CookingTimer(minutes: 1)))

        // 등록 전에 만들어진 빈 목록이 늦게 도착해도 지우지 않는다.
        store.applyAlarmStates([:])
        #expect(store.runs.map(\.id) == [run.id])

        // 한 번 시스템에서 확인된 뒤 사라지면 제거한다.
        store.applyAlarmStates([run.id: .countdown])
        store.applyAlarmStates([:])
        #expect(store.runs.isEmpty)
    }

    @Test func runsPersistAndDropMissingOnLaunch() async throws {
        let defaults = makeDefaults()
        let scheduler = FakeCookingTimerScheduler()
        let store = CookingTimerStore(defaults: defaults, scheduler: scheduler)
        let a = try #require(try await store.start(CookingTimer(minutes: 1), at: start))
        let b = try #require(try await store.start(CookingTimer(minutes: 2), at: start.addingTimeInterval(1)))

        // 시스템 상태를 읽을 수 없으면 저장된 실행을 그대로 둔다.
        let unknown = FakeCookingTimerScheduler()
        #expect(CookingTimerStore(defaults: defaults, scheduler: unknown).runs.map(\.id) == [a.id, b.id])

        // 앱이 꺼진 사이 a 가 울리고 꺼졌다면 다시 켤 때 제거된다.
        let relaunched = FakeCookingTimerScheduler()
        relaunched.states = [b.id: .countdown]
        #expect(CookingTimerStore(defaults: defaults, scheduler: relaunched).runs.map(\.id) == [b.id])
    }

    // MARK: - 진행 중 섹션 표시 (#44)

    @Test func hidesRunningSectionWithoutSavedTimers() {
        let store = CookingTimerStore(defaults: makeDefaults(), scheduler: FakeCookingTimerScheduler())
        #expect(store.timers.isEmpty)
        #expect(store.showsRunningSection == false)
    }

    @Test func showsRunningSectionWithSavedTimersEvenWhenIdle() {
        let store = CookingTimerStore(defaults: makeDefaults(), scheduler: FakeCookingTimerScheduler())
        store.add(CookingTimer(label: "너구리", minutes: 5))
        #expect(store.runs.isEmpty)
        #expect(store.showsRunningSection)
    }

    @Test func hidesRunningSectionAfterDeletingLastTimer() async throws {
        let store = CookingTimerStore(defaults: makeDefaults(), scheduler: FakeCookingTimerScheduler())
        let ramen = CookingTimer(label: "너구리", minutes: 5)
        store.add(ramen)
        _ = try #require(try await store.start(ramen, at: start))
        #expect(store.showsRunningSection)

        store.delete(id: ramen.id)
        #expect(store.runs.isEmpty)
        #expect(store.showsRunningSection == false)
    }

    @Test func keepsRunningSectionWhileRunsRemainWithoutTimers() async throws {
        let defaults = makeDefaults()
        let store = CookingTimerStore(defaults: defaults, scheduler: FakeCookingTimerScheduler())
        // 저장하지 않은 타이머로 시작한 실행만 남은 경우에도 실행을 숨기지 않는다.
        _ = try #require(try await store.start(CookingTimer(minutes: 1), at: start))
        #expect(store.timers.isEmpty)
        #expect(store.showsRunningSection)
    }
}
