import Foundation

/// 알람이 반복되는 요일. 일요일부터 토요일 순서로 정렬된다.
nonisolated enum AlarmWeekday: Int, CaseIterable, Codable, Comparable, Identifiable, Sendable {
    case sunday = 1
    case monday
    case tuesday
    case wednesday
    case thursday
    case friday
    case saturday

    var id: Int { rawValue }

    /// 요일 칩 · 요약에 쓰는 한 글자 이름
    var shortName: String {
        switch self {
        case .sunday: "일"
        case .monday: "월"
        case .tuesday: "화"
        case .wednesday: "수"
        case .thursday: "목"
        case .friday: "금"
        case .saturday: "토"
        }
    }

    /// AlarmKit 반복 일정에 넘기는 요일 값
    var localeWeekday: Locale.Weekday {
        switch self {
        case .sunday: .sunday
        case .monday: .monday
        case .tuesday: .tuesday
        case .wednesday: .wednesday
        case .thursday: .thursday
        case .friday: .friday
        case .saturday: .saturday
        }
    }

    static let weekdays: Set<AlarmWeekday> = [.monday, .tuesday, .wednesday, .thursday, .friday]
    static let weekend: Set<AlarmWeekday> = [.saturday, .sunday]
    /// 매일. 새 알람의 기본 반복 요일이다.
    static let everyDay: Set<AlarmWeekday> = Set(allCases)

    static func < (lhs: AlarmWeekday, rhs: AlarmWeekday) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// 반복 요일 요약. 선택이 없으면 "반복 안 함", 7일 모두면 "매일", 월~금이면 "주중", 토 · 일이면 "주말",
    /// 그 외에는 "월 수 금" 처럼 나열한다. 요일이 비어 있을 수 있는 건 일반 그룹 알람뿐이다.
    static func summary(for days: Set<AlarmWeekday>) -> String {
        if days.isEmpty { return "반복 안 함" }
        if days.count == allCases.count { return "매일" }
        if days == weekdays { return "주중" }
        if days == weekend { return "주말" }
        return days.sorted().map(\.shortName).joined(separator: " ")
    }

    /// 반복 요일을 정규화한다. 비어 있으면 매일로 본다.
    /// `allowsEmpty` 가 true 면(일반 그룹의 "반복 안 함") 빈 선택을 그대로 둔다.
    static func normalized(_ days: Set<AlarmWeekday>, allowsEmpty: Bool = false) -> Set<AlarmWeekday> {
        days.isEmpty && !allowsEmpty ? everyDay : days
    }

    /// 이 날짜의 요일
    static func of(_ date: Date, calendar: Calendar = .current) -> AlarmWeekday {
        AlarmWeekday(rawValue: calendar.component(.weekday, from: date)) ?? .sunday
    }

    /// 요일 칩을 눌렀을 때의 선택 결과.
    /// `allowsEmpty` 가 false 면(출근 그룹) 마지막 남은 요일은 해제할 수 없다. 일반 그룹은 모두 해제해 "반복 안 함" 으로 둘 수 있다.
    static func toggling(_ day: AlarmWeekday, in days: Set<AlarmWeekday>, allowsEmpty: Bool = false) -> Set<AlarmWeekday> {
        var result = days
        if result.contains(day) {
            guard allowsEmpty || result.count > 1 else { return days }
            result.remove(day)
        } else {
            result.insert(day)
        }
        return result
    }

    /// 실제로 울릴 요일. 선택이 없으면 매일 울린다.
    static func effectiveDays(for days: Set<AlarmWeekday>) -> [AlarmWeekday] {
        days.isEmpty ? allCases : days.sorted()
    }
}
