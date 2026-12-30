import AlarmKit
import Foundation

/// AlarmKit 에 등록된 알람 하나. AlarmKit 의 `Alarm` 은 직접 만들 수 없어, 판단에 필요한 값만 옮긴다.
nonisolated struct RegisteredAlarm: Hashable, Sendable {
    /// 언제 울리도록 등록했는지
    enum Schedule: Hashable, Sendable {
        /// 정해진 시점에 한 번 ("반복 안 함" 알람 · 빠른 알람)
        case fixed(Date)
        /// 요일 반복
        case repeating
        /// 울릴 시각 없이 카운트다운만 있다. 요리 타이머가 이렇게 등록되고, 알람 탭의 알람은 항상 시각이 있다.
        case timer
    }

    let id: UUID
    var state: Alarm.State
    var schedule: Schedule
    /// 매주 반복 알람이 울리는 요일. 반복 알람이 아니거나 알 수 없으면 nil.
    var weekdays: Set<AlarmWeekday>?

    init(id: UUID, state: Alarm.State, schedule: Schedule, weekdays: Set<AlarmWeekday>? = nil) {
        self.id = id
        self.state = state
        self.schedule = schedule
        self.weekdays = weekdays
    }
}

extension RegisteredAlarm {
    nonisolated init(_ alarm: Alarm) {
        let schedule: Schedule = switch alarm.schedule {
        case .fixed(let date): .fixed(date)
        case .relative: .repeating
        case nil: .timer
        // 모르는 종류는 우리 알람이라고 확신할 수 없으니 타이머처럼 건드리지 않는다.
        @unknown default: .timer
        }
        var weekdays: Set<AlarmWeekday>?
        if case .relative(let relative) = alarm.schedule, case .weekly(let days) = relative.repeats {
            weekdays = Set(days.compactMap { day in AlarmWeekday.allCases.first { $0.localeWeekday == day } })
        }
        self.init(id: alarm.id, state: alarm.state, schedule: schedule, weekdays: weekdays)
    }
}

/// 알람 탭의 알람을 시스템에 등록 · 취소한다.
/// `AlarmStore` 는 이 프로토콜에만 의존해, 단위 테스트에서는 등록 지연 · 취소 실패를 흉내 내는 가짜 구현을 넣는다.
protocol AlarmScheduling: AnyObject {
    var authorizationState: AlarmManager.AuthorizationState { get }
    func requestAuthorization() async throws -> AlarmManager.AuthorizationState
    /// 이미 등록된 ID 로 다시 등록하면 에러를 던진다.
    /// `alarm` 은 `configuration` 으로 등록될 알람의 ID · 일정이다 (AlarmKit 설정은 값을 읽을 수 없어 따로 넘긴다).
    func schedule(_ alarm: RegisteredAlarm, configuration: sending AlarmManager.AlarmConfiguration<RingeeAlarmMetadata>) async throws
    /// 등록되지 않은 ID 면 에러를 던진다.
    func cancel(id: UUID) throws
    /// 울리는 소리를 끈다.
    func stop(id: UUID) throws
    /// 지금 등록된 알람 (요리 타이머 포함)
    func registeredAlarms() throws -> [RegisteredAlarm]
    /// 등록된 알람이 바뀔 때마다 전체 목록을 내보낸다. 받는 시점에는 이미 예전 목록일 수 있다.
    func alarmUpdates() -> AsyncStream<[RegisteredAlarm]>
    func authorizationUpdates() -> AsyncStream<AlarmManager.AuthorizationState>
}

final class AlarmKitAlarmScheduler: AlarmScheduling {
    private let manager = AlarmManager.shared

    var authorizationState: AlarmManager.AuthorizationState { manager.authorizationState }

    func requestAuthorization() async throws -> AlarmManager.AuthorizationState {
        try await AlarmManager.shared.requestAuthorization()
    }

    func schedule(_ alarm: RegisteredAlarm, configuration: sending AlarmManager.AlarmConfiguration<RingeeAlarmMetadata>) async throws {
        _ = try await AlarmManager.shared.schedule(id: alarm.id, configuration: configuration)
    }

    func cancel(id: UUID) throws {
        try manager.cancel(id: id)
    }

    func stop(id: UUID) throws {
        try manager.stop(id: id)
    }

    func registeredAlarms() throws -> [RegisteredAlarm] {
        try manager.alarms.map(RegisteredAlarm.init)
    }

    func alarmUpdates() -> AsyncStream<[RegisteredAlarm]> {
        let updates = manager.alarmUpdates
        return AsyncStream { continuation in
            let task = Task {
                for await alarms in updates {
                    continuation.yield(alarms.map(RegisteredAlarm.init))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func authorizationUpdates() -> AsyncStream<AlarmManager.AuthorizationState> {
        let updates = manager.authorizationUpdates
        return AsyncStream { continuation in
            let task = Task {
                for await state in updates {
                    continuation.yield(state)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
