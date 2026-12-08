import Foundation

/// 요리 탭의 "모음" 에 저장해 두는 타이머 (예: 라면 5분).
/// 진행 상태는 담지 않는다. 시작한 타이머의 카운트다운은 별도 실행 모델이 맡는다. (#25)
nonisolated struct CookingTimer: Codable, Identifiable, Hashable, Sendable {
    /// 휠로 고를 수 있는 최대 시간 23:59:59
    static let maxDurationSeconds = 23 * 3600 + 59 * 60 + 59

    let id: UUID
    /// 사용자가 붙인 이름. 비어 있으면 시간으로 표시한다 (`displayName`).
    var label: String
    /// 전체 시간 (초). 항상 0 ... `maxDurationSeconds` 로 맞춘다.
    var durationSeconds: Int {
        didSet {
            let clamped = Self.clamped(durationSeconds)
            if clamped != durationSeconds { durationSeconds = clamped }
        }
    }
    /// 다 됐을 때 울릴 사운드. 알람과 같은 사운드 목록을 쓴다.
    var sound: AlarmSound

    init(
        id: UUID = UUID(),
        label: String = "",
        durationSeconds: Int,
        sound: AlarmSound = .systemDefault
    ) {
        self.id = id
        self.label = label
        self.durationSeconds = Self.clamped(durationSeconds)
        self.sound = sound
    }

    init(
        id: UUID = UUID(),
        label: String = "",
        hours: Int = 0,
        minutes: Int = 0,
        seconds: Int = 0,
        sound: AlarmSound = .systemDefault
    ) {
        self.init(
            id: id,
            label: label,
            durationSeconds: hours * 3600 + minutes * 60 + seconds,
            sound: sound
        )
    }

    // MARK: - 시 · 분 · 초

    var hours: Int {
        get { durationSeconds / 3600 }
        set { durationSeconds = newValue * 3600 + minutes * 60 + seconds }
    }

    var minutes: Int {
        get { durationSeconds % 3600 / 60 }
        set { durationSeconds = hours * 3600 + newValue * 60 + seconds }
    }

    var seconds: Int {
        get { durationSeconds % 60 }
        set { durationSeconds = hours * 3600 + minutes * 60 + newValue }
    }

    var duration: TimeInterval { TimeInterval(durationSeconds) }

    /// 합계 0초인 타이머는 저장 · 시작할 수 없다.
    var isValid: Bool { durationSeconds > 0 }

    /// 빠른 추가 칩 (+10초 · +1분 등) 용. 23:59:59 에서 멈춘다.
    mutating func add(seconds delta: Int) {
        durationSeconds += delta
    }

    // MARK: - 표시

    /// 목록에 보일 이름. 레이블이 비어 있으면 "4분 30초" 처럼 시간으로 표시한다.
    var displayName: String {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? durationText : trimmed
    }

    /// 시계 형식 시간. 1시간 미만이면 "5:00", 이상이면 "1:05:00".
    var timeText: String { Self.timeText(seconds: durationSeconds) }

    /// 한국어 시간 ("4분 30초", "1시간 5분", "30초").
    var durationText: String { Self.durationText(seconds: durationSeconds) }

    /// 띄어쓰기 없는 한국어 시간 ("3분30초"). 진행 행의 전체 시간 등 좁은 곳에 쓴다.
    var compactDurationText: String { Self.durationText(seconds: durationSeconds, separator: "") }

    /// 남은 시간 등 임의의 초를 "5:00" / "1:05:00" 으로 표시한다.
    static func timeText(seconds total: Int) -> String {
        let total = max(0, total)
        let h = total / 3600
        let m = total % 3600 / 60
        let s = total % 60
        let ss = s < 10 ? "0\(s)" : "\(s)"
        guard h > 0 else { return "\(m):\(ss)" }
        let mm = m < 10 ? "0\(m)" : "\(m)"
        return "\(h):\(mm):\(ss)"
    }

    /// 0 인 단위는 빼고 "1시간 5분" 처럼 표시한다. 0초면 "0초".
    static func durationText(seconds total: Int, separator: String = " ") -> String {
        let total = max(0, total)
        let h = total / 3600
        let m = total % 3600 / 60
        let s = total % 60
        var parts: [String] = []
        if h > 0 { parts.append("\(h)시간") }
        if m > 0 { parts.append("\(m)분") }
        if s > 0 || parts.isEmpty { parts.append("\(s)초") }
        return parts.joined(separator: separator)
    }

    // MARK: - Private

    private static func clamped(_ value: Int) -> Int {
        min(max(value, 0), maxDurationSeconds)
    }
}
