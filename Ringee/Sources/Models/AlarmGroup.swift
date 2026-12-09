import Foundation

/// 알람이 속한 그룹. 출근 그룹은 사무실 · 재택 두 하위 그룹으로 나뉘고, 나머지는 일반 그룹이다.
/// 목록은 출근(사무실 → 재택) → 일반 순서로 보여 준다.
nonisolated enum AlarmGroup: String, CaseIterable, Codable, Identifiable, Sendable {
    case office
    case home
    case general

    var id: String { rawValue }

    /// 화면에 보이는 그룹 이름
    var title: String {
        switch self {
        case .office: "사무실"
        case .home: "재택"
        case .general: "일반"
        }
    }

    /// 그룹을 나타내는 SF Symbol
    var systemImage: String {
        switch self {
        case .office: "building.2"
        case .home: "house"
        case .general: "alarm"
        }
    }

    /// 출근 그룹(사무실 · 재택)에 속하는지
    var isCommute: Bool { self != .general }

    /// 출근 그룹의 하위 그룹. 목록에 이 순서로 보인다.
    static let commuteGroups: [AlarmGroup] = [.office, .home]

    /// 출근 그룹 제목
    static let commuteTitle = "출근"

    /// 그룹에 속한 알람만 골라 시각순으로 정렬한다.
    static func items(in group: AlarmGroup, from items: [AlarmItem]) -> [AlarmItem] {
        items
            .filter { $0.group == group }
            .sorted { ($0.minuteOfDay, $0.label) < ($1.minuteOfDay, $1.label) }
    }

    /// 하위 그룹 캡션 ("사무실 · 월 화 목"). 요일은 하위 그룹이 소유한 요일(`CommuteSchedule`)을 쓰고,
    /// 요일이 없으면 그룹 이름만 쓴다.
    func caption(weekdays: Set<AlarmWeekday>) -> String {
        guard !weekdays.isEmpty else { return title }
        return "\(title) · " + weekdays.sorted().map(\.shortName).joined(separator: " ")
    }

    /// VoiceOver 로 읽는 하위 그룹 캡션 ("사무실, 월 화 목요일")
    func accessibilityCaption(weekdays: Set<AlarmWeekday>) -> String {
        guard !weekdays.isEmpty else { return title }
        return "\(title), " + weekdays.sorted().map(\.shortName).joined(separator: " ") + "요일"
    }
}
