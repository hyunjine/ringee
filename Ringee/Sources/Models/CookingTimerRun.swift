import Foundation

/// "진행 중" 섹션의 타이머 한 번 실행분.
/// 같은 `CookingTimer` 를 두 번 시작하면 실행이 두 개 생기므로, 실행은 자체 `id` 를 가진다.
/// `id` 는 AlarmKit 알람 ID 로도 쓴다.
nonisolated struct CookingTimerRun: Codable, Identifiable, Hashable, Sendable {
    enum State: Codable, Hashable, Sendable {
        /// 카운트다운 중. `endDate` 에 울린다.
        case running(endDate: Date)
        /// 일시정지. 남은 시간(초)을 기억한다.
        case paused(remaining: TimeInterval)
        /// 0 에 도달해 울리는 중. 사용자가 끄면 실행이 사라진다.
        case alerting
    }

    let id: UUID
    /// 시작한 모음 타이머의 ID. 모음에서 지우면 이 ID 로 실행을 함께 정지한다.
    let timerID: CookingTimer.ID
    let label: String
    /// 전체 시간 (초)
    let durationSeconds: Int
    let sound: AlarmSound
    /// 시작 시각. "진행 중" 정렬 기준.
    let startedAt: Date
    var state: State

    init(id: UUID = UUID(), timer: CookingTimer, startedAt: Date = .now) {
        self.id = id
        self.timerID = timer.id
        self.label = timer.displayName
        self.durationSeconds = timer.durationSeconds
        self.sound = timer.sound
        self.startedAt = startedAt
        self.state = .running(endDate: startedAt.addingTimeInterval(timer.duration))
    }

    var duration: TimeInterval { TimeInterval(durationSeconds) }

    var isPaused: Bool {
        if case .paused = state { true } else { false }
    }

    var isAlerting: Bool {
        if case .alerting = state { true } else { false }
    }

    /// 전체 시간 표시 ("3분30초")
    var compactDurationText: String {
        CookingTimer.durationText(seconds: durationSeconds, separator: "")
    }

    // MARK: - 남은 시간

    /// `date` 시점의 남은 시간 (0 ... duration)
    func remaining(at date: Date) -> TimeInterval {
        let value: TimeInterval = switch state {
        case .running(let endDate): endDate.timeIntervalSince(date)
        case .paused(let remaining): remaining
        case .alerting: 0
        }
        return min(max(value, 0), duration)
    }

    /// 남은 시간 표시용 초. 시작 직후 "5:00" 이 보이도록 올림한다.
    func remainingSeconds(at date: Date) -> Int {
        Int(remaining(at: date).rounded(.up))
    }

    /// 지난 비율 (0 ... 1)
    func progress(at date: Date) -> Double {
        guard duration > 0 else { return 1 }
        return 1 - remaining(at: date) / duration
    }

    /// 카운트다운 중이면 진행 바 · 남은 시간 텍스트에 쓸 구간 (일시정지 시간을 뺀 가상의 시작 ... 종료)
    var runningInterval: ClosedRange<Date>? {
        guard case .running(let endDate) = state else { return nil }
        return endDate.addingTimeInterval(-duration)...endDate
    }

    // MARK: - 상태 변경

    /// 카운트다운 중일 때만 일시정지한다.
    mutating func pause(at date: Date) {
        guard case .running = state else { return }
        state = .paused(remaining: remaining(at: date))
    }

    /// 일시정지 상태일 때만 남은 시간으로 다시 카운트다운한다.
    mutating func resume(at date: Date) {
        guard case .paused(let remaining) = state else { return }
        state = .running(endDate: date.addingTimeInterval(remaining))
    }
}

extension Array where Element == CookingTimerRun {
    /// "진행 중" 섹션 순서: 먼저 시작한 것부터 (같으면 ID 로 고정)
    func sortedByStart() -> [CookingTimerRun] {
        sorted {
            ($0.startedAt, $0.id.uuidString) < ($1.startedAt, $1.id.uuidString)
        }
    }
}
