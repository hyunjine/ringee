import Foundation

/// 알람 시트에서 편집 중인 값. 저장 전까지 저장소에 반영하지 않는다.
/// 그룹(사무실 · 재택 · 일반)을 바꿔도 시각 · 레이블 · 사운드 · 다시 알림 값은 그대로 두고, 요일 영역만 그 그룹 규칙을 따른다.
/// - 사무실 · 재택: 하위 그룹이 소유한 요일(`CommuteSchedule`)을 미리 보기로 바꾸고, 저장할 때 저장소에 반영한다.
/// - 일반: 알람의 반복 요일. 비우면 "반복 안 함".
nonisolated struct AlarmDraft: Equatable, Sendable {
    var group: AlarmGroup
    var hour: Int
    var minute: Int
    var label: String
    var sound: AlarmSound
    var snoozeEnabled: Bool
    var snoozeMinutes: Int
    var excludesHolidays: Bool
    /// 일반 그룹일 때의 반복 요일. 출근 그룹으로 바꿨다 돌아와도 유지된다.
    var generalWeekdays: Set<AlarmWeekday>
    /// 출근 요일 미리 보기. nil 이면 아직 정하지 않은 상태다 (`effectiveSchedule` 참고).
    private(set) var commuteSchedule: CommuteSchedule?
    /// 시트를 열 때의 저장소 출근 요일. 저장할 때 바뀌었는지 비교한다.
    let savedCommuteSchedule: CommuteSchedule?

    /// 다시 알림 연기 시간 선택지 (분)
    static let snoozeMinuteOptions = [1, 3, 5, 9, 10, 15]

    init(
        editing item: AlarmItem?,
        group: AlarmGroup,
        commuteSchedule: CommuteSchedule?,
        now: Date = .now,
        calendar: Calendar = .current
    ) {
        let components = calendar.dateComponents([.hour, .minute], from: now)
        self.group = item?.group ?? group
        hour = item?.hour ?? components.hour ?? 0
        minute = item?.minute ?? components.minute ?? 0
        label = item?.label ?? ""
        sound = item?.sound ?? .systemDefault
        snoozeEnabled = item?.snoozeEnabled ?? true
        snoozeMinutes = item?.snoozeMinutes ?? AlarmItem.defaultSnoozeMinutes
        excludesHolidays = item?.excludesHolidays ?? false
        generalWeekdays = item?.group == .general ? item?.weekdays ?? [] : AlarmWeekday.everyDay
        self.commuteSchedule = commuteSchedule
        savedCommuteSchedule = commuteSchedule
    }

    // MARK: - 요일

    /// 화면에 보이는 출근 요일. 아직 정하지 않았으면 선택한 하위 그룹이 월–금을 모두 갖는 것으로 본다
    /// (첫 출근 알람을 그대로 저장했을 때 저장소가 정하는 요일과 같다).
    var effectiveSchedule: CommuteSchedule {
        commuteSchedule ?? CommuteSchedule.unset.setting(CommuteSchedule.workdays, for: group.isCommute ? group : .office)
    }

    /// 지금 그룹의 요일 칩에 보이는 선택
    var selectedWeekdays: Set<AlarmWeekday> {
        group.isCommute ? effectiveSchedule.weekdays(for: group) : generalWeekdays
    }

    /// 지금 그룹의 요일 칩 목록. 출근 그룹은 월–금, 일반은 일–토.
    var chipDays: [AlarmWeekday] {
        group.isCommute ? CommuteSchedule.workdays.sorted() : AlarmWeekday.allCases
    }

    /// 요일 칩을 누른다. 출근 그룹은 하위 그룹 요일을 바꾸고 다른 쪽을 월–금 − 이쪽으로 보완한다 (모두 해제 가능, 그 그룹은 울리지 않음).
    /// 일반 그룹은 모두 해제하면 "반복 안 함" 이다.
    mutating func toggle(_ day: AlarmWeekday) {
        let toggled = AlarmWeekday.toggling(day, in: selectedWeekdays, allowsEmpty: true)
        if group.isCommute {
            commuteSchedule = effectiveSchedule.setting(toggled, for: group)
        } else {
            generalWeekdays = toggled
        }
    }

    /// 요일 칩 아래 회색 안내 ("재택 알람은 울리지 않아요"). 일반 그룹이거나 안내할 것이 없으면 nil.
    var silencedNotice: String? {
        group.isCommute ? effectiveSchedule.silencedNotice(editing: group) : nil
    }

    /// 일반 그룹의 "반복" 요약 ("반복 안 함" · "주중" 등)
    var repeatSummary: String { AlarmWeekday.summary(for: generalWeekdays) }

    /// 저장할 때 저장소에 반영할 출근 요일 변경. 바뀐 것이 없으면 nil.
    /// 출근 그룹으로 저장하면 그 하위 그룹 요일을, 일반 그룹으로 저장하면서 미리 보기만 바꿨다면 사무실 요일을 넘긴다
    /// (`setting(_:for:)` 은 한쪽 요일로 다른 쪽이 정해지므로 어느 쪽을 넘겨도 같은 결과다).
    var commuteWeekdaysChange: (days: Set<AlarmWeekday>, group: AlarmGroup)? {
        if group.isCommute {
            let schedule = effectiveSchedule
            guard schedule != savedCommuteSchedule else { return nil }
            return (schedule.weekdays(for: group), group)
        }
        guard let commuteSchedule, commuteSchedule != savedCommuteSchedule else { return nil }
        return (commuteSchedule.weekdays(for: .office), .office)
    }

    // MARK: - 다시 알림

    /// 연기 시간 선택지. 예전에 저장한 값이 목록에 없으면 그 값도 넣어 그대로 보이게 한다.
    var snoozeOptions: [Int] {
        Self.snoozeMinuteOptions.contains(snoozeMinutes)
            ? Self.snoozeMinuteOptions
            : (Self.snoozeMinuteOptions + [snoozeMinutes]).sorted()
    }

    // MARK: - 저장

    /// 저장할 알람. 출근 알람의 요일은 저장소가 하위 그룹 요일로 맞추므로, 여기서는 비지 않은 값만 넘긴다.
    var item: AlarmItem {
        let weekdays: Set<AlarmWeekday>
        if group.isCommute {
            let days = selectedWeekdays
            weekdays = days.isEmpty ? CommuteSchedule.workdays : days
        } else {
            weekdays = generalWeekdays
        }
        return AlarmItem(
            hour: hour,
            minute: minute,
            weekdays: weekdays,
            excludesHolidays: excludesHolidays,
            snoozeEnabled: snoozeEnabled,
            snoozeMinutes: snoozeMinutes,
            label: label.trimmingCharacters(in: .whitespacesAndNewlines),
            sound: sound,
            group: group
        )
    }
}
