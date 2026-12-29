import AlarmKit
import Foundation

/// 버튼 한 번으로 등록하는 "N분 뒤" 알람 (#67). 반복 없이 울리고, 울림을 끝내거나 끄면 목록에서 사라진다.
/// 울릴 때 "다시 알림" 을 누르면 `snoozeMinutes` 분 뒤 다시 울리고, 그동안은 목록에 남는다.
/// 시 · 분이 아니라 울릴 시점(초 포함)을 저장하고, 편집 · 그룹 · 반복이 없어 `AlarmItem` 과 따로 둔다.
nonisolated struct QuickAlarm: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    /// 울릴 시점. 버튼을 누른 순간 + N분.
    let fireDate: Date
    /// 등록할 때의 빠른 알람 사운드 (#73). 나중에 설정을 바꿔도 그대로 둔다.
    var sound: AlarmSound

    /// 섹션 제목이자 시스템 알람 화면에 보이는 이름
    static let title = "빠른 알람"

    /// 버튼으로 고르는 시간 (분)
    static let minuteOptions = [5, 10, 20, 30, 60]

    /// "다시 알림" 을 눌렀을 때 다시 울리기까지의 시간 (분)
    static let snoozeMinutes = 5

    init(id: UUID = UUID(), fireDate: Date, sound: AlarmSound = .systemDefault) {
        self.id = id
        self.fireDate = fireDate
        self.sound = sound
    }

    init(minutes: Int, after date: Date, sound: AlarmSound = .systemDefault) {
        self.init(fireDate: date.addingTimeInterval(TimeInterval(minutes * 60)), sound: sound)
    }

    /// 1.1.0 이 저장한 데이터에는 사운드가 없다. 그때는 기본 사운드로만 울렸다.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(UUID.self, forKey: .id),
            fireDate: try container.decode(Date.self, forKey: .fireDate),
            sound: try container.decodeIfPresent(AlarmSound.self, forKey: .sound) ?? .systemDefault
        )
    }

    /// 같은 버튼을 잇달아 누른 것으로 보고 한 번만 등록하는 간격 (초)
    static let repeatedTapInterval: TimeInterval = 1

    /// 같은 버튼을 마지막으로 받아들인 `last` 에서 1초가 지나지 않았는지. 시계가 뒤로 갔으면 새로 누른 것으로 본다.
    static func isRepeatedTap(at date: Date, last: Date?) -> Bool {
        guard let last else { return false }
        return (0..<repeatedTapInterval).contains(date.timeIntervalSince(last))
    }

    /// 울릴 순서대로 정렬한다. 시각이 아니라 시점으로 비교해 자정을 넘겨도 순서가 맞다.
    static func sorted(_ alarms: some Sequence<QuickAlarm>) -> [QuickAlarm] {
        alarms.sorted { ($0.fireDate, $0.id.uuidString) < ($1.fireDate, $1.id.uuidString) }
    }

    // MARK: - 문구

    /// 분을 "10분" · "1시간" · "1시간 5분" 으로
    static func durationText(minutes: Int) -> String {
        let (hours, minutes) = minutes.quotientAndRemainder(dividingBy: 60)
        if hours == 0 { return "\(minutes)분" }
        return minutes == 0 ? "\(hours)시간" : "\(hours)시간 \(minutes)분"
    }

    /// 목록 행의 부제. 울리기 시작한 뒤에는 남은 시간 대신 상태를 보여 준다.
    func subtitle(state: Alarm.State?, now: Date) -> String {
        switch state {
        case .alerting: "울리는 중"
        case .countdown, .paused: "\(Self.durationText(minutes: Self.snoozeMinutes)) 간격 다시 알림 대기 중"
        default: remainingText(now: now)
        }
    }

    /// 울리기 전의 부제 ("10분 뒤 울림"). 남은 시간을 분 단위로 올림하고, 최소 1분으로 보여 준다.
    func remainingText(now: Date) -> String {
        // 시점끼리 더하고 빼며 생기는 부동소수점 오차로 1분이 더해지지 않도록 1ms 를 뺀다.
        let minutes = ((fireDate.timeIntervalSince(now) - 0.001) / 60).rounded(.up)
        return "\(Self.durationText(minutes: max(1, Int(minutes)))) 뒤 울림"
    }

    /// 부제가 바뀌는 시점의 기준. 여기서 1분 간격으로 가면 남은 시간이 정확히 N분인 순간과 맞는다.
    /// 버튼의 가장 긴 시간만큼 앞이라 등록한 순간보다 늦지 않다.
    var remainingTextStart: Date {
        fireDate.addingTimeInterval(-TimeInterval((Self.minuteOptions.max() ?? 0) * 60))
    }

    /// 등록된 뒤 VoiceOver 로 알리는 문구 ("오전 9시 51분 알람 등록됨")
    func registeredAnnouncement(calendar: Calendar = .current) -> String {
        let components = calendar.dateComponents([.hour, .minute], from: fireDate)
        let hour = components.hour ?? 0
        let minute = components.minute ?? 0
        let hourText = "\(hour < 12 ? "오전" : "오후") \(hour % 12 == 0 ? 12 : hour % 12)시"
        return (minute == 0 ? hourText : "\(hourText) \(minute)분") + " 알람 등록됨"
    }
}
