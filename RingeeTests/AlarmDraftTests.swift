import Foundation
import Testing
@testable import Ringee

/// 알람 시트의 편집 값 (#21)
struct AlarmDraftTests {
    private let officeMonTue = CommuteSchedule(office: [.monday, .tuesday])

    @Test func switchingGroupKeepsSharedValues() {
        let item = AlarmItem(
            hour: 7, minute: 30, weekdays: [.monday], snoozeEnabled: false, snoozeMinutes: 5,
            label: "기상", sound: .bell
        )
        var draft = AlarmDraft(editing: item, group: .general, commuteSchedule: officeMonTue)
        draft.group = .office
        draft.group = .home
        #expect(draft.hour == 7 && draft.minute == 30)
        #expect(draft.label == "기상")
        #expect(draft.sound == .bell)
        #expect(!draft.snoozeEnabled)
        #expect(draft.snoozeMinutes == 5)
        // 일반 요일도 다시 돌아오면 그대로다.
        draft.group = .general
        #expect(draft.selectedWeekdays == [.monday])
    }

    @Test func weekdayAreaFollowsGroup() {
        var draft = AlarmDraft(editing: nil, group: .office, commuteSchedule: officeMonTue)
        #expect(draft.chipDays == [.monday, .tuesday, .wednesday, .thursday, .friday])
        #expect(draft.selectedWeekdays == [.monday, .tuesday])
        draft.group = .home
        #expect(draft.selectedWeekdays == [.wednesday, .thursday, .friday])
        draft.group = .general
        #expect(draft.chipDays == AlarmWeekday.allCases)
        #expect(draft.selectedWeekdays.isEmpty)
    }

    @Test func togglingCommuteDayComplementsOtherGroup() {
        var draft = AlarmDraft(editing: nil, group: .office, commuteSchedule: officeMonTue)
        draft.toggle(.wednesday)
        #expect(draft.selectedWeekdays == [.monday, .tuesday, .wednesday])
        #expect(draft.effectiveSchedule.weekdays(for: .home) == [.thursday, .friday])
        #expect(draft.silencedNotice == nil)
        let change = draft.commuteWeekdaysChange
        #expect(change?.group == .office)
        #expect(change?.days == [.monday, .tuesday, .wednesday])
    }

    @Test func selectingAllWorkdaysSilencesOtherGroup() {
        var draft = AlarmDraft(editing: nil, group: .office, commuteSchedule: officeMonTue)
        for day in [AlarmWeekday.wednesday, .thursday, .friday] { draft.toggle(day) }
        #expect(draft.silencedNotice == "재택 알람은 울리지 않아요")
        draft.group = .home
        #expect(draft.selectedWeekdays.isEmpty)
        #expect(draft.silencedNotice == "재택 알람은 울리지 않아요")
        // 출근 알람은 빈 요일로 저장하지 않는다 (저장소가 하위 그룹 요일로 맞춘다).
        #expect(!draft.item.weekdays.isEmpty)
        #expect(!draft.item.isOneTime)
    }

    @Test func commuteDaysCanAllBeCleared() {
        var draft = AlarmDraft(editing: nil, group: .office, commuteSchedule: officeMonTue)
        draft.toggle(.monday)
        draft.toggle(.tuesday)
        #expect(draft.selectedWeekdays.isEmpty)
        #expect(draft.silencedNotice == "사무실 알람은 울리지 않아요")
    }

    @Test func noChangeWhenScheduleUntouched() {
        var draft = AlarmDraft(editing: nil, group: .office, commuteSchedule: officeMonTue)
        #expect(draft.commuteWeekdaysChange == nil)
        draft.toggle(.wednesday)
        draft.toggle(.wednesday)
        #expect(draft.commuteWeekdaysChange == nil)
    }

    @Test func savingGeneralDiscardsCommuteChange() {
        var draft = AlarmDraft(editing: nil, group: .office, commuteSchedule: officeMonTue)
        draft.toggle(.friday)
        draft.group = .general
        #expect(draft.commuteWeekdaysChange == nil)
        // 다시 출근 그룹으로 돌아와 저장하면 그 그룹의 요일로 반영한다.
        draft.group = .home
        #expect(draft.commuteWeekdaysChange?.group == .home)
        #expect(draft.commuteWeekdaysChange?.days == [.wednesday, .thursday])
    }

    @Test func unsetScheduleDefaultsToAllWorkdaysForSelectedGroup() {
        var draft = AlarmDraft(editing: nil, group: .home, commuteSchedule: nil)
        #expect(draft.selectedWeekdays == AlarmWeekday.weekdays)
        #expect(draft.silencedNotice == "사무실 알람은 울리지 않아요")
        #expect(draft.commuteWeekdaysChange?.group == .home)
        draft.group = .general
        #expect(draft.commuteWeekdaysChange == nil)
    }

    @Test func generalDaysCanBeEmptyForOneTime() {
        var draft = AlarmDraft(editing: nil, group: .general, commuteSchedule: nil)
        draft.toggle(.monday)
        #expect(draft.selectedWeekdays == [.monday])
        #expect(!draft.item.isOneTime)
        // 마지막 요일도 해제해 다시 "반복 안 함" 으로 둘 수 있다.
        draft.toggle(.monday)
        #expect(draft.selectedWeekdays.isEmpty)
        #expect(draft.repeatSummary == "반복 안 함")
        #expect(draft.item.isOneTime)
    }

    /// 새 일반 알람은 "반복 안 함" 으로 시작해 한 번만 울린다 (#57)
    @Test func newGeneralAlarmDefaultsToOneTime() {
        let draft = AlarmDraft(editing: nil, group: .general, commuteSchedule: nil)
        #expect(draft.selectedWeekdays.isEmpty)
        #expect(draft.repeatSummary == "반복 안 함")
        #expect(draft.item.weekdays.isEmpty)
        #expect(draft.item.isOneTime)
    }

    /// 새 출근 알람을 만들다가 일반으로 바꿔도 "반복 안 함" 이다 (#57)
    @Test func newCommuteAlarmSwitchedToGeneralIsOneTime() {
        var draft = AlarmDraft(editing: nil, group: .office, commuteSchedule: officeMonTue)
        draft.group = .general
        #expect(draft.repeatSummary == "반복 안 함")
        #expect(draft.item.isOneTime)
    }

    /// 저장된 출근 알람을 편집하며 일반으로 바꾸면 출근 요일을 이어받지 않고 "반복 안 함" 에서 시작한다 (#57)
    @Test func editingCommuteAlarmSwitchedToGeneralStartsOneTime() {
        let item = AlarmItem(hour: 8, minute: 0, weekdays: [.monday, .tuesday], label: "", sound: .bell, group: .office)
        var draft = AlarmDraft(editing: item, group: .office, commuteSchedule: officeMonTue)
        draft.group = .general
        #expect(draft.selectedWeekdays.isEmpty)
        #expect(draft.repeatSummary == "반복 안 함")
        #expect(draft.item.group == .general)
        #expect(draft.item.isOneTime)
    }

    /// 저장된 일반 알람의 반복 요일은 그대로 불러온다
    @Test func editingGeneralAlarmKeepsWeekdays() {
        let item = AlarmItem(hour: 7, minute: 0, weekdays: AlarmWeekday.everyDay, label: "", sound: .bell, group: .general)
        let draft = AlarmDraft(editing: item, group: .general, commuteSchedule: nil)
        #expect(draft.selectedWeekdays == AlarmWeekday.everyDay)
        #expect(draft.repeatSummary == "매일")
        #expect(!draft.item.isOneTime)
    }

    @Test func editingMovesAlarmToSelectedGroup() {
        let item = AlarmItem(hour: 7, minute: 0, weekdays: [.monday], label: "기상", sound: .bell)
        var draft = AlarmDraft(editing: item, group: .general, commuteSchedule: officeMonTue)
        #expect(draft.group == .general)
        draft.group = .home
        #expect(draft.item.group == .home)
        #expect(draft.item.weekdays == [.wednesday, .thursday, .friday])
    }

    @Test func newAlarmDefaults() {
        let draft = AlarmDraft(editing: nil, group: .home, commuteSchedule: officeMonTue)
        #expect(draft.group == .home)
        #expect(draft.snoozeEnabled)
        #expect(draft.snoozeMinutes == 9)
        #expect(draft.label.isEmpty)
    }

    @Test func snoozeOptionsKeepUnlistedSavedValue() {
        var draft = AlarmDraft(editing: nil, group: .general, commuteSchedule: nil)
        #expect(draft.snoozeOptions == [1, 3, 5, 9, 10, 15])
        draft.snoozeMinutes = 20
        #expect(draft.snoozeOptions == [1, 3, 5, 9, 10, 15, 20])
        draft.snoozeMinutes = 7
        #expect(draft.snoozeOptions == [1, 3, 5, 7, 9, 10, 15])
    }
}
