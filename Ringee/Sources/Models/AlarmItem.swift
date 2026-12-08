import Foundation

/// 앱이 기억하는 알람 정보. AlarmKit 의 `Alarm` 에는 레이블 · 사운드 등이 없어 따로 저장한다.
/// 사용자가 삭제하기 전까지는 울린 뒤에도 목록에 남는다.
nonisolated struct AlarmItem: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    var hour: Int
    var minute: Int
    /// 반복 요일. 기본값은 매일이다.
    /// 일반 그룹은 비어 있을 수 있고, 그때는 "반복 안 함" (다음에 오는 그 시각에 한 번만 울림) 이다.
    /// 출근 그룹은 항상 하나 이상이다.
    var weekdays: Set<AlarmWeekday>
    /// 공휴일에는 울리지 않음.
    var excludesHolidays: Bool
    var snoozeEnabled: Bool
    /// 다시 알림까지 기다리는 시간 (분)
    var snoozeMinutes: Int
    var label: String
    var sound: AlarmSound
    /// 꺼 두면 AlarmKit 에는 등록하지 않고 목록에만 남긴다.
    var isEnabled: Bool
    /// 사무실 · 재택(출근) · 일반 그룹. 그룹이 없던 예전 데이터는 일반으로 읽는다.
    var group: AlarmGroup

    static let defaultSnoozeMinutes = 9

    init(
        id: UUID = UUID(),
        hour: Int,
        minute: Int,
        weekdays: Set<AlarmWeekday> = AlarmWeekday.everyDay,
        excludesHolidays: Bool = false,
        snoozeEnabled: Bool = true,
        snoozeMinutes: Int = AlarmItem.defaultSnoozeMinutes,
        label: String,
        sound: AlarmSound,
        isEnabled: Bool = true,
        group: AlarmGroup = .general
    ) {
        self.id = id
        self.hour = hour
        self.minute = minute
        self.weekdays = AlarmWeekday.normalized(weekdays, allowsEmpty: group == .general)
        self.excludesHolidays = excludesHolidays
        self.snoozeEnabled = snoozeEnabled
        self.snoozeMinutes = snoozeMinutes
        self.label = label
        self.sound = sound
        self.isEnabled = isEnabled
        self.group = group
    }

    /// 반복 요일 요약 ("매일", "주중", "월 수 금" 등)
    var repeatSummary: String { AlarmWeekday.summary(for: weekdays) }

    /// 반복 없이 한 번만 울리는 알람인지 ("반복 안 함"). 일반 그룹에서 요일을 하나도 고르지 않은 경우다.
    /// 울린 뒤에는 꺼진 채로 목록에 남고, 다시 켜면 다음에 오는 그 시각으로 등록된다.
    var isOneTime: Bool { group == .general && weekdays.isEmpty }

    /// 목록 행의 부제. 출근 그룹은 레이블만, 일반 그룹은 "레이블, 반복 요약",
    /// 한 번만 울리는 일반 알람은 "레이블, 11월 27일 (금)" 처럼 울릴 날짜를 붙인다.
    var listSubtitle: String { listSubtitle(now: .now) }

    func listSubtitle(now: Date, calendar: Calendar = .current) -> String {
        if group.isCommute { return label }
        if isOneTime { return "\(label), \(Self.dateText(for: nextOccurrence(after: now, calendar: calendar), calendar: calendar))" }
        return "\(label), \(repeatSummary)"
    }

    /// `date` 이후 처음 오는 이 알람 시각. 오늘 그 시각이 아직 안 지났으면 오늘, 지났으면(같은 분 포함) 내일이다.
    func nextOccurrence(after date: Date, calendar: Calendar = .current) -> Date {
        Self.nextOccurrence(hour: hour, minute: minute, after: date, calendar: calendar)
    }

    static func nextOccurrence(hour: Int, minute: Int, after date: Date, calendar: Calendar = .current) -> Date {
        let components = DateComponents(hour: hour, minute: minute, second: 0)
        return calendar.nextDate(after: date, matching: components, matchingPolicy: .nextTime)
            ?? date.addingTimeInterval(24 * 60 * 60)
    }

    /// "11월 27일 (금)" 형식의 날짜
    static func dateText(for date: Date, calendar: Calendar = .current) -> String {
        let components = calendar.dateComponents([.month, .day], from: date)
        let weekday = AlarmWeekday.of(date, calendar: calendar)
        return "\(components.month ?? 0)월 \(components.day ?? 0)일 (\(weekday.shortName))"
    }

    /// 정렬 · 비교용 하루 중 분 단위 시각
    var minuteOfDay: Int { hour * 60 + minute }

    /// 오늘 날짜에 이 알람 시각을 붙인 값. 화면에 시각을 표시할 때 쓴다.
    var timeOfDay: Date {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: .now) ?? .now
    }

    // MARK: - Codable

    private enum CodingKeys: String, CodingKey {
        case id, hour, minute, weekdays, excludesHolidays, snoozeEnabled, snoozeMinutes, label, sound, isEnabled, group
        /// 요일이 빈 것이 "반복 안 함" 이라는 표시. 이 키가 없던 예전 데이터의 빈 요일은 매일 반복이었다.
        case oneTime
    }

    /// 1.0.0 MVP 가 저장한 날짜 기반 알람의 키
    private enum LegacyKeys: String, CodingKey {
        case date
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        label = try container.decode(String.self, forKey: .label)
        sound = try container.decodeIfPresent(AlarmSound.self, forKey: .sound) ?? .systemDefault
        // 그룹이 없던 예전 데이터는 일반 그룹으로 옮긴다.
        group = try container.decodeIfPresent(AlarmGroup.self, forKey: .group) ?? .general
        // 요일이 없거나 비어 있던 예전 데이터는 매일 반복으로 읽는다.
        // "반복 안 함" 으로 저장한 일반 알람(oneTime == true)만 빈 요일을 그대로 둔다.
        let oneTime = try container.decodeIfPresent(Bool.self, forKey: .oneTime) ?? false
        weekdays = AlarmWeekday.normalized(
            try container.decodeIfPresent(Set<AlarmWeekday>.self, forKey: .weekdays) ?? [],
            allowsEmpty: oneTime && group == .general
        )
        excludesHolidays = try container.decodeIfPresent(Bool.self, forKey: .excludesHolidays) ?? false
        snoozeEnabled = try container.decodeIfPresent(Bool.self, forKey: .snoozeEnabled) ?? true
        snoozeMinutes = try container.decodeIfPresent(Int.self, forKey: .snoozeMinutes) ?? Self.defaultSnoozeMinutes
        // isEnabled 가 없던 예전 데이터는 켜진 알람으로 읽는다.
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true

        if let hour = try container.decodeIfPresent(Int.self, forKey: .hour),
           let minute = try container.decodeIfPresent(Int.self, forKey: .minute) {
            self.hour = hour
            self.minute = minute
        } else {
            // 예전 데이터: 고정 날짜의 시각만 가져와 매일 반복 알람으로 옮긴다.
            let legacy = try decoder.container(keyedBy: LegacyKeys.self)
            let date = try legacy.decode(Date.self, forKey: .date)
            let components = Calendar.current.dateComponents([.hour, .minute], from: date)
            hour = components.hour ?? 0
            minute = components.minute ?? 0
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(hour, forKey: .hour)
        try container.encode(minute, forKey: .minute)
        try container.encode(weekdays, forKey: .weekdays)
        try container.encode(excludesHolidays, forKey: .excludesHolidays)
        try container.encode(snoozeEnabled, forKey: .snoozeEnabled)
        try container.encode(snoozeMinutes, forKey: .snoozeMinutes)
        try container.encode(label, forKey: .label)
        try container.encode(sound, forKey: .sound)
        try container.encode(isEnabled, forKey: .isEnabled)
        try container.encode(group, forKey: .group)
        try container.encode(isOneTime, forKey: .oneTime)
    }
}
