import Foundation
import Testing
@testable import Ringee

struct RingeeTests {
    @Test func metadataIsCodable() throws {
        let data = try JSONEncoder().encode(RingeeAlarmMetadata())
        _ = try JSONDecoder().decode(RingeeAlarmMetadata.self, from: data)
    }

    @Test func alarmItemWithoutIsEnabledDecodesAsEnabled() throws {
        let json = """
        {"id":"\(UUID().uuidString)","date":0,"label":"기상","sound":"bell"}
        """
        let item = try JSONDecoder().decode(AlarmItem.self, from: Data(json.utf8))
        #expect(item.isEnabled)
    }

    @Test func alarmItemIsEnabledRoundTrips() throws {
        let item = AlarmItem(hour: 7, minute: 0, label: "기상", sound: .bell, isEnabled: false)
        let decoded = try JSONDecoder().decode(AlarmItem.self, from: JSONEncoder().encode(item))
        #expect(decoded.isEnabled == false)
        #expect(decoded.label == item.label)
    }
}

struct AlarmWeekdayTests {
    @Test func summaryForNoSelectionIsNoRepeat() {
        #expect(AlarmWeekday.summary(for: []) == "반복 안 함")
    }

    @Test func summaryForAllDaysIsDaily() {
        #expect(AlarmWeekday.summary(for: Set(AlarmWeekday.allCases)) == "매일")
    }

    @Test func summaryForWeekdaysAndWeekend() {
        #expect(AlarmWeekday.summary(for: AlarmWeekday.weekdays) == "주중")
        #expect(AlarmWeekday.summary(for: AlarmWeekday.weekend) == "주말")
    }

    @Test func summaryListsDaysInOrder() {
        #expect(AlarmWeekday.summary(for: [.friday, .monday, .wednesday]) == "월 수 금")
        #expect(AlarmWeekday.summary(for: [.saturday, .sunday, .monday]) == "일 월 토")
    }

    @Test func noSelectionRepeatsEveryDay() {
        #expect(AlarmWeekday.effectiveDays(for: []) == AlarmWeekday.allCases)
        #expect(AlarmWeekday.effectiveDays(for: [.friday, .monday]) == [.monday, .friday])
    }

    @Test func emptySelectionNormalizesToEveryDay() {
        #expect(AlarmWeekday.normalized([]) == AlarmWeekday.everyDay)
        #expect(AlarmWeekday.normalized([.monday]) == [.monday])
    }

    @Test func togglingKeepsLastSelectedDay() {
        #expect(AlarmWeekday.toggling(.monday, in: [.monday]) == [.monday])
        #expect(AlarmWeekday.toggling(.monday, in: [.monday, .friday]) == [.friday])
        #expect(AlarmWeekday.toggling(.sunday, in: [.monday]) == [.monday, .sunday])
    }

    @Test func newItemDefaultsToEveryDay() {
        let item = AlarmItem(hour: 7, minute: 0, label: "", sound: .systemDefault)
        #expect(item.weekdays == AlarmWeekday.everyDay)
        #expect(item.repeatSummary == "매일")
    }

    @Test func mapsToLocaleWeekdays() {
        #expect(AlarmWeekday.allCases.map(\.localeWeekday)
            == [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday])
    }
}

struct AlarmItemCodingTests {
    @Test func roundTrips() throws {
        let item = AlarmItem(
            hour: 7, minute: 30, weekdays: AlarmWeekday.weekdays, excludesHolidays: true,
            snoozeEnabled: false, snoozeMinutes: 5, label: "기상", sound: .bell
        )
        let decoded = try JSONDecoder().decode(AlarmItem.self, from: JSONEncoder().encode(item))
        #expect(decoded == item)
    }

    /// 1.0.0 MVP 가 저장한 날짜 기반 알람은 그 시각의 매일 반복 알람으로 옮겨진다.
    @Test func migratesLegacyDateItem() throws {
        let id = UUID()
        var components = DateComponents()
        components.year = 2026
        components.month = 11
        components.day = 25
        components.hour = 6
        components.minute = 45
        let date = try #require(Calendar.current.date(from: components))
        let legacy: [String: Any] = [
            "id": id.uuidString,
            "date": date.timeIntervalSinceReferenceDate,
            "label": "기상",
            "sound": "chime",
        ]
        let data = try JSONSerialization.data(withJSONObject: legacy)
        let item = try JSONDecoder().decode(AlarmItem.self, from: data)

        #expect(item.id == id)
        #expect(item.hour == 6)
        #expect(item.minute == 45)
        #expect(item.weekdays == AlarmWeekday.everyDay)
        #expect(item.repeatSummary == "매일")
        #expect(item.snoozeEnabled)
        #expect(item.snoozeMinutes == AlarmItem.defaultSnoozeMinutes)
        #expect(item.sound == .chime)
        #expect(item.group == .general)
    }
}

struct AlarmGroupTests {
    @Test func titles() {
        #expect(AlarmGroup.allCases.map(\.title) == ["사무실", "재택", "일반"])
        #expect(AlarmGroup.commuteGroups == [.office, .home])
        #expect(AlarmGroup.office.isCommute)
        #expect(AlarmGroup.home.isCommute)
        #expect(!AlarmGroup.general.isCommute)
    }

    @Test func newItemDefaultsToGeneral() {
        let item = AlarmItem(hour: 7, minute: 0, label: "기상", sound: .bell)
        #expect(item.group == .general)
    }

    /// 그룹이 없던 예전 데이터는 일반 그룹으로 읽는다.
    @Test func itemWithoutGroupDecodesAsGeneral() throws {
        let json = """
        {"id":"\(UUID().uuidString)","hour":7,"minute":30,"weekdays":[2,3],"label":"기상","sound":"bell","isEnabled":true}
        """
        let item = try JSONDecoder().decode(AlarmItem.self, from: Data(json.utf8))
        #expect(item.group == .general)
        #expect(item.hour == 7)
        #expect(item.weekdays == [.monday, .tuesday])
    }

    @Test func groupRoundTrips() throws {
        for group in AlarmGroup.allCases {
            let item = AlarmItem(hour: 8, minute: 0, label: "출근", sound: .beep, group: group)
            let decoded = try JSONDecoder().decode(AlarmItem.self, from: JSONEncoder().encode(item))
            #expect(decoded.group == group)
            #expect(decoded == item)
        }
    }

    @Test func itemsInGroupAreSortedByTime() {
        let items = [
            AlarmItem(hour: 9, minute: 0, label: "b", sound: .bell, group: .office),
            AlarmItem(hour: 7, minute: 30, label: "a", sound: .bell, group: .office),
            AlarmItem(hour: 6, minute: 0, label: "c", sound: .bell, group: .home),
            AlarmItem(hour: 8, minute: 0, label: "d", sound: .bell, isEnabled: false, group: .office),
        ]
        #expect(AlarmGroup.items(in: .office, from: items).map(\.label) == ["a", "d", "b"])
        #expect(AlarmGroup.items(in: .home, from: items).map(\.label) == ["c"])
        #expect(AlarmGroup.items(in: .general, from: items).isEmpty)
    }

    @Test func captionListsSharedWeekdays() {
        let items = [
            AlarmItem(hour: 7, minute: 0, weekdays: [.thursday, .monday, .tuesday], label: "", sound: .bell, group: .office),
            AlarmItem(hour: 8, minute: 0, weekdays: [.monday, .tuesday, .thursday], label: "", sound: .bell, group: .office),
            AlarmItem(hour: 8, minute: 0, weekdays: [.wednesday, .friday], label: "", sound: .bell, group: .home),
        ]
        #expect(AlarmGroup.office.caption(for: items) == "사무실 · 월 화 목")
        #expect(AlarmGroup.home.caption(for: items) == "재택 · 수 금")
    }

    @Test func captionWithoutSharedWeekdaysIsTitleOnly() {
        let items = [
            AlarmItem(hour: 7, minute: 0, weekdays: [.monday], label: "", sound: .bell, group: .office),
            AlarmItem(hour: 8, minute: 0, weekdays: [.tuesday], label: "", sound: .bell, group: .office),
        ]
        #expect(AlarmGroup.office.caption(for: items) == "사무실")
        #expect(AlarmGroup.home.caption(for: items) == "재택")
    }

    @Test func listSubtitleDependsOnGroup() {
        let office = AlarmItem(
            hour: 7, minute: 0, weekdays: AlarmWeekday.weekdays, label: "기상", sound: .bell, group: .office
        )
        let general = AlarmItem(hour: 7, minute: 0, weekdays: AlarmWeekday.weekdays, label: "기상", sound: .bell)
        #expect(office.listSubtitle == "기상")
        #expect(general.listSubtitle == "기상, 주중")
    }
}

/// 일반 알람 "반복 안 함" (#22)
struct OneTimeAlarmTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))!
    }

    @Test func generalAlarmKeepsEmptyWeekdays() {
        let item = AlarmItem(hour: 7, minute: 0, weekdays: [], label: "기상", sound: .bell)
        #expect(item.weekdays.isEmpty)
        #expect(item.isOneTime)
        #expect(item.repeatSummary == "반복 안 함")
    }

    @Test func commuteAlarmStillNormalizesEmptyWeekdays() {
        for group in AlarmGroup.commuteGroups {
            let item = AlarmItem(hour: 7, minute: 0, weekdays: [], label: "출근", sound: .bell, group: group)
            #expect(item.weekdays == AlarmWeekday.everyDay)
            #expect(!item.isOneTime)
        }
    }

    @Test func repeatingGeneralAlarmIsNotOneTime() {
        let item = AlarmItem(hour: 7, minute: 0, weekdays: [.monday], label: "기상", sound: .bell)
        #expect(!item.isOneTime)
    }

    @Test func togglingAllowsEmptyOnlyWhenRequested() {
        #expect(AlarmWeekday.toggling(.monday, in: [.monday], allowsEmpty: true).isEmpty)
        #expect(AlarmWeekday.toggling(.monday, in: [.monday]) == [.monday])
        #expect(AlarmWeekday.normalized([], allowsEmpty: true).isEmpty)
    }

    @Test func nextOccurrenceIsTodayBeforeAlarmTime() {
        let item = AlarmItem(hour: 7, minute: 30, weekdays: [], label: "", sound: .bell)
        #expect(item.nextOccurrence(after: date(2026, 11, 27, 6, 0), calendar: calendar) == date(2026, 11, 27, 7, 30))
        #expect(item.nextOccurrence(after: date(2026, 11, 27, 7, 29, 59), calendar: calendar) == date(2026, 11, 27, 7, 30))
    }

    @Test func nextOccurrenceIsTomorrowAtOrAfterAlarmTime() {
        let item = AlarmItem(hour: 7, minute: 30, weekdays: [], label: "", sound: .bell)
        #expect(item.nextOccurrence(after: date(2026, 11, 27, 7, 30), calendar: calendar) == date(2026, 11, 28, 7, 30))
        #expect(item.nextOccurrence(after: date(2026, 11, 27, 22, 0), calendar: calendar) == date(2026, 11, 28, 7, 30))
    }

    @Test func nextOccurrenceRollsOverMonthAndYear() {
        let item = AlarmItem(hour: 0, minute: 0, weekdays: [], label: "", sound: .bell)
        #expect(item.nextOccurrence(after: date(2026, 11, 30, 23, 59), calendar: calendar) == date(2026, 12, 1, 0, 0))
        #expect(item.nextOccurrence(after: date(2026, 12, 31, 8, 0), calendar: calendar) == date(2027, 1, 1, 0, 0))
    }

    @Test func dateText() {
        #expect(AlarmItem.dateText(for: date(2026, 11, 27, 7, 0), calendar: calendar) == "11월 27일 (금)")
        #expect(AlarmItem.dateText(for: date(2027, 1, 1, 0, 0), calendar: calendar) == "1월 1일 (금)")
    }

    @Test func listSubtitleShowsNextDateForOneTimeAlarm() {
        let oneTime = AlarmItem(hour: 7, minute: 0, weekdays: [], label: "기상", sound: .bell)
        #expect(oneTime.listSubtitle(now: date(2026, 11, 26, 22, 0), calendar: calendar) == "기상, 11월 27일 (금)")
        #expect(oneTime.listSubtitle(now: date(2026, 11, 27, 6, 0), calendar: calendar) == "기상, 11월 27일 (금)")
        let repeating = AlarmItem(hour: 7, minute: 0, weekdays: AlarmWeekday.weekdays, label: "기상", sound: .bell)
        #expect(repeating.listSubtitle(now: date(2026, 11, 26, 22, 0), calendar: calendar) == "기상, 주중")
    }

    @Test func oneTimeRoundTrips() throws {
        let item = AlarmItem(hour: 7, minute: 0, weekdays: [], label: "기상", sound: .bell)
        let decoded = try JSONDecoder().decode(AlarmItem.self, from: JSONEncoder().encode(item))
        #expect(decoded == item)
        #expect(decoded.isOneTime)
    }

    /// #10 ~ #18 사이에 저장된 빈 요일(= 매일 반복) 데이터는 그대로 매일 반복으로 읽는다.
    @Test func legacyEmptyWeekdaysDecodeAsEveryDay() throws {
        let json = """
        {"id":"\(UUID().uuidString)","hour":7,"minute":0,"weekdays":[],"label":"기상","sound":"bell","isEnabled":true}
        """
        let item = try JSONDecoder().decode(AlarmItem.self, from: Data(json.utf8))
        #expect(item.weekdays == AlarmWeekday.everyDay)
        #expect(!item.isOneTime)
    }

    @Test func legacyAllDaysStaysAllDays() throws {
        let json = """
        {"id":"\(UUID().uuidString)","hour":7,"minute":0,"weekdays":[1,2,3,4,5,6,7],"label":"기상","sound":"bell","group":"general"}
        """
        let item = try JSONDecoder().decode(AlarmItem.self, from: Data(json.utf8))
        #expect(item.weekdays == AlarmWeekday.everyDay)
        #expect(item.repeatSummary == "매일")
    }

    @Test func oneTimeFlagIgnoredForCommuteGroup() throws {
        let json = """
        {"id":"\(UUID().uuidString)","hour":7,"minute":0,"weekdays":[],"label":"출근","sound":"bell","group":"office","oneTime":true}
        """
        let item = try JSONDecoder().decode(AlarmItem.self, from: Data(json.utf8))
        #expect(item.weekdays == AlarmWeekday.everyDay)
    }

    @Test func firedOneTimeAlarmsAreDetected() {
        let fired = AlarmItem(hour: 7, minute: 0, weekdays: [], label: "울림", sound: .bell)
        let scheduled = AlarmItem(hour: 8, minute: 0, weekdays: [], label: "대기", sound: .bell)
        let disabled = AlarmItem(hour: 9, minute: 0, weekdays: [], label: "꺼짐", sound: .bell, isEnabled: false)
        let repeating = AlarmItem(hour: 10, minute: 0, label: "반복", sound: .bell)
        let ids = AlarmStore.firedOneTimeIDs(
            in: [fired, scheduled, disabled, repeating],
            liveIDs: [scheduled.id]
        )
        #expect(ids == [fired.id])
    }
}
