import Foundation

/// 출근 그룹(사무실 · 재택)의 요일. 요일은 알람이 아니라 하위 그룹이 소유한다.
/// 사무실 · 재택은 월–금을 겹치지 않게 나눠 가지며, 한쪽을 바꾸면 다른 쪽은 월–금 − 이쪽이 된다.
/// 토 · 일은 출근 그룹에 들어가지 않는다.
/// 요일이 하나도 없는 하위 그룹의 알람은 울리지 않는다 (목록에는 남는다).
nonisolated struct CommuteSchedule: Codable, Hashable, Sendable {
    private(set) var office: Set<AlarmWeekday>
    private(set) var home: Set<AlarmWeekday>

    /// 출근 그룹이 나눠 가질 수 있는 요일 (월–금)
    static let workdays: Set<AlarmWeekday> = AlarmWeekday.weekdays

    /// 아직 요일을 정하지 않은 상태. 두 하위 그룹 모두 요일이 없다.
    static let unset = CommuteSchedule(office: [], home: [])

    private init(office: Set<AlarmWeekday>, home: Set<AlarmWeekday>) {
        self.office = office
        self.home = home
    }

    /// 사무실 요일로 만든다. 재택은 월–금 − 사무실.
    init(office days: Set<AlarmWeekday>) {
        self = Self.unset.setting(days, for: .office)
    }

    /// 하위 그룹의 요일. 일반 그룹은 항상 비어 있다.
    func weekdays(for group: AlarmGroup) -> Set<AlarmWeekday> {
        switch group {
        case .office: office
        case .home: home
        case .general: []
        }
    }

    /// `group` 의 요일을 `days` 로 바꾼 결과. 토 · 일은 버리고, 다른 하위 그룹은 월–금 − `days` 가 된다.
    /// 일반 그룹이면 그대로 둔다.
    func setting(_ days: Set<AlarmWeekday>, for group: AlarmGroup) -> CommuteSchedule {
        let days = days.intersection(Self.workdays)
        let others = Self.workdays.subtracting(days)
        switch group {
        case .office: return CommuteSchedule(office: days, home: others)
        case .home: return CommuteSchedule(office: others, home: days)
        case .general: return self
        }
    }

    /// 요일이 없어 알람이 울리지 않는 하위 그룹 (사무실 → 재택 순서)
    var silencedGroups: [AlarmGroup] {
        AlarmGroup.commuteGroups.filter { weekdays(for: $0).isEmpty }
    }

    /// `group` 의 요일 칩 아래 띄울 회색 안내. 다른 하위 그룹이 월–금을 모두 내줘 비면
    /// "재택 알람은 울리지 않아요" 처럼 그쪽을, 이쪽이 비면 이쪽을 안내한다. 둘 다 요일이 있으면 nil.
    func silencedNotice(editing group: AlarmGroup) -> String? {
        guard group.isCommute else { return nil }
        if let other = group.otherCommuteGroup, weekdays(for: other).isEmpty, !weekdays(for: group).isEmpty {
            return other.silencedNotice
        }
        if weekdays(for: group).isEmpty { return group.silencedNotice }
        return nil
    }

    /// 저장된 요일이 없던 예전 데이터의 요일을 기존 출근 알람에서 정한다.
    /// - 사무실 알람이 있으면: 사무실 = 사무실 알람 요일의 합 ∩ 월–금, 재택 = 나머지
    /// - 재택 알람만 있으면: 재택 = 재택 알람 요일의 합 ∩ 월–금, 사무실 = 나머지
    /// - 출근 알람이 없으면 nil (요일 미설정으로 두고, 첫 출근 알람이 요일을 정한다)
    static func migrated(from items: [AlarmItem]) -> CommuteSchedule? {
        for group in AlarmGroup.commuteGroups {
            let groupItems = items.filter { $0.group == group }
            guard !groupItems.isEmpty else { continue }
            let days = groupItems.reduce(into: Set<AlarmWeekday>()) { $0.formUnion($1.weekdays) }
            return unset.setting(days, for: group)
        }
        return nil
    }
}

nonisolated extension AlarmGroup {
    /// 출근 그룹의 다른 하위 그룹 (사무실 ↔ 재택). 일반 그룹은 nil.
    var otherCommuteGroup: AlarmGroup? {
        switch self {
        case .office: .home
        case .home: .office
        case .general: nil
        }
    }

    /// 요일이 없어 울리지 않는 하위 그룹 안내 ("재택 알람은 울리지 않아요")
    var silencedNotice: String { "\(title) 알람은 울리지 않아요" }
}
