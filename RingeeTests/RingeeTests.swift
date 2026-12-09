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
            hour: 7, minute: 30, weekdays: AlarmWeekday.weekdays,
            snoozeEnabled: false, snoozeMinutes: 5, label: "기상", sound: .bell
        )
        let decoded = try JSONDecoder().decode(AlarmItem.self, from: JSONEncoder().encode(item))
        #expect(decoded == item)
    }

    /// 공휴일 제외 기능을 없애기 전에 저장한 `excludesHolidays` 키는 무시하고 읽으며, 다시 저장하면 빠진다.
    @Test func ignoresLegacyExcludesHolidaysKey() throws {
        let id = UUID()
        let legacy: [String: Any] = [
            "id": id.uuidString,
            "hour": 7,
            "minute": 30,
            "weekdays": [2, 3],
            "excludesHolidays": true,
            "label": "기상",
            "sound": "bell",
        ]
        let item = try JSONDecoder().decode(AlarmItem.self, from: JSONSerialization.data(withJSONObject: legacy))
        #expect(item.id == id)
        #expect(item.hour == 7 && item.minute == 30)
        #expect(item.weekdays == [.monday, .tuesday])

        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(item)) as? [String: Any]
        #expect(encoded?["excludesHolidays"] == nil)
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

    @Test func captionListsSubgroupWeekdays() {
        #expect(AlarmGroup.office.caption(weekdays: [.thursday, .monday, .tuesday]) == "사무실 · 월 화 목")
        #expect(AlarmGroup.home.caption(weekdays: [.friday, .wednesday]) == "재택 · 수 금")
    }

    @Test func captionWithoutWeekdaysIsTitleOnly() {
        #expect(AlarmGroup.office.caption(weekdays: []) == "사무실")
        #expect(AlarmGroup.home.caption(weekdays: []) == "재택")
    }

    @Test func accessibilityCaptionReadsWeekdays() {
        #expect(AlarmGroup.office.accessibilityCaption(weekdays: [.thursday, .monday, .tuesday]) == "사무실, 월 화 목요일")
        #expect(AlarmGroup.home.accessibilityCaption(weekdays: []) == "재택")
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

struct CommuteScheduleTests {
    @Test func settingOfficeMakesHomeTheComplement() {
        let schedule = CommuteSchedule.unset.setting([.monday, .tuesday, .wednesday], for: .office)
        #expect(schedule.weekdays(for: .office) == [.monday, .tuesday, .wednesday])
        #expect(schedule.weekdays(for: .home) == [.thursday, .friday])
        #expect(schedule.weekdays(for: .general).isEmpty)
    }

    @Test func settingHomeMakesOfficeTheComplement() {
        let schedule = CommuteSchedule(office: [.monday]).setting([.monday, .friday], for: .home)
        #expect(schedule.weekdays(for: .home) == [.monday, .friday])
        #expect(schedule.weekdays(for: .office) == [.tuesday, .wednesday, .thursday])
    }

    @Test func weekendIsNeverCommute() {
        let schedule = CommuteSchedule.unset.setting([.saturday, .sunday, .monday], for: .office)
        #expect(schedule.weekdays(for: .office) == [.monday])
        #expect(schedule.weekdays(for: .home) == [.tuesday, .wednesday, .thursday, .friday])
        let weekendOnly = CommuteSchedule.unset.setting(AlarmWeekday.weekend, for: .home)
        #expect(weekendOnly.weekdays(for: .home).isEmpty)
        #expect(weekendOnly.weekdays(for: .office) == AlarmWeekday.weekdays)
    }

    @Test func takingAllFiveSilencesTheOther() {
        let schedule = CommuteSchedule(office: AlarmWeekday.everyDay)
        #expect(schedule.weekdays(for: .office) == AlarmWeekday.weekdays)
        #expect(schedule.weekdays(for: .home).isEmpty)
        #expect(schedule.silencedGroups == [.home])
        #expect(schedule.silencedNotice(editing: .office) == "재택 알람은 울리지 않아요")
        #expect(schedule.silencedNotice(editing: .home) == "재택 알람은 울리지 않아요")
    }

    @Test func noticeWhenOfficeIsEmpty() {
        let schedule = CommuteSchedule(office: [])
        #expect(schedule.silencedGroups == [.office])
        #expect(schedule.silencedNotice(editing: .home) == "사무실 알람은 울리지 않아요")
        #expect(schedule.silencedNotice(editing: .office) == "사무실 알람은 울리지 않아요")
    }

    @Test func noNoticeWhenBothHaveDays() {
        let schedule = CommuteSchedule(office: [.monday, .tuesday])
        #expect(schedule.silencedGroups.isEmpty)
        #expect(schedule.silencedNotice(editing: .office) == nil)
        #expect(schedule.silencedNotice(editing: .general) == nil)
    }

    @Test func unsetSilencesBoth() {
        #expect(CommuteSchedule.unset.silencedGroups == [.office, .home])
    }

    @Test func settingGeneralIsIgnored() {
        let schedule = CommuteSchedule(office: [.monday])
        #expect(schedule.setting([.friday], for: .general) == schedule)
    }

    @Test func roundTrips() throws {
        let schedule = CommuteSchedule(office: [.monday, .thursday])
        let decoded = try JSONDecoder().decode(CommuteSchedule.self, from: JSONEncoder().encode(schedule))
        #expect(decoded == schedule)
    }

    @Test func migratesFromOfficeAlarms() {
        let items = [
            AlarmItem(hour: 7, minute: 0, weekdays: [.monday, .tuesday, .saturday], label: "", sound: .bell, group: .office),
            AlarmItem(hour: 8, minute: 0, weekdays: [.wednesday], label: "", sound: .bell, group: .office),
            AlarmItem(hour: 9, minute: 0, weekdays: [.monday], label: "", sound: .bell, group: .home),
        ]
        let schedule = CommuteSchedule.migrated(from: items)
        #expect(schedule?.weekdays(for: .office) == [.monday, .tuesday, .wednesday])
        #expect(schedule?.weekdays(for: .home) == [.thursday, .friday])
    }

    @Test func migratesFromHomeAlarmsOnly() {
        let items = [
            AlarmItem(hour: 9, minute: 0, weekdays: [.friday, .sunday], label: "", sound: .bell, group: .home),
            AlarmItem(hour: 9, minute: 0, weekdays: [.monday], label: "", sound: .bell),
        ]
        let schedule = CommuteSchedule.migrated(from: items)
        #expect(schedule?.weekdays(for: .home) == [.friday])
        #expect(schedule?.weekdays(for: .office) == [.monday, .tuesday, .wednesday, .thursday])
    }

    @Test func noMigrationWithoutCommuteAlarms() {
        let items = [AlarmItem(hour: 9, minute: 0, label: "", sound: .bell)]
        #expect(CommuteSchedule.migrated(from: items) == nil)
        #expect(CommuteSchedule.migrated(from: []) == nil)
    }
}

/// AlarmKit 권한 없이 돌 수 있도록 꺼진 알람 · 울리지 않는 하위 그룹의 알람으로 저장소 동작을 확인한다.
@MainActor
struct AlarmStoreCommuteTests {
    private func makeDefaults(items: [AlarmItem]) throws -> UserDefaults {
        let suite = "RingeeTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defaults.set(try JSONEncoder().encode(items), forKey: "ringee.alarmItems")
        return defaults
    }

    @Test func migratesScheduleFromExistingAlarms() throws {
        let defaults = try makeDefaults(items: [
            AlarmItem(hour: 7, minute: 0, weekdays: [.monday, .tuesday, .sunday], label: "", sound: .bell, isEnabled: false, group: .office),
        ])
        let store = AlarmStore(defaults: defaults)
        #expect(store.commuteWeekdays(for: .office) == [.monday, .tuesday])
        #expect(store.commuteWeekdays(for: .home) == [.wednesday, .thursday, .friday])
        #expect(defaults.data(forKey: "ringee.commuteSchedule") != nil)

        // 다시 읽어도 저장된 요일을 쓴다.
        let reloaded = AlarmStore(defaults: defaults)
        #expect(reloaded.commuteSchedule == store.commuteSchedule)
    }

    @Test func noScheduleWithoutCommuteAlarms() throws {
        let defaults = try makeDefaults(items: [
            AlarmItem(hour: 7, minute: 0, label: "", sound: .bell, isEnabled: false),
        ])
        let store = AlarmStore(defaults: defaults)
        #expect(store.commuteSchedule == nil)
        #expect(store.commuteWeekdays(for: .office).isEmpty)
        #expect(store.commuteWeekdays(for: .home).isEmpty)
    }

    @Test func settingWeekdaysUpdatesEveryCommuteAlarm() async throws {
        let defaults = try makeDefaults(items: [
            AlarmItem(hour: 7, minute: 0, weekdays: [.monday], label: "o1", sound: .bell, isEnabled: false, group: .office),
            AlarmItem(hour: 8, minute: 0, weekdays: [.monday], label: "o2", sound: .bell, isEnabled: false, group: .office),
            AlarmItem(hour: 9, minute: 0, weekdays: [.friday], label: "h1", sound: .bell, isEnabled: false, group: .home),
            AlarmItem(hour: 6, minute: 0, weekdays: [.sunday], label: "g1", sound: .bell, isEnabled: false),
        ])
        let store = AlarmStore(defaults: defaults)
        try await store.setCommuteWeekdays([.monday, .saturday], for: .home)

        #expect(store.commuteWeekdays(for: .home) == [.monday])
        #expect(store.commuteWeekdays(for: .office) == [.tuesday, .wednesday, .thursday, .friday])
        for item in store.items {
            switch item.group {
            case .office: #expect(item.weekdays == [.tuesday, .wednesday, .thursday, .friday])
            case .home: #expect(item.weekdays == [.monday])
            case .general: #expect(item.weekdays == [.sunday])
            }
        }
        #expect(store.items.count == 4)
        #expect(AlarmGroup.office.caption(weekdays: store.commuteWeekdays(for: .office)) == "사무실 · 화 수 목 금")
    }

    @Test func silencedGroupKeepsAlarmsButDoesNotRing() async throws {
        let home = AlarmItem(hour: 9, minute: 0, weekdays: [.friday], label: "h1", sound: .bell, isEnabled: true, group: .home)
        let defaults = try makeDefaults(items: [
            AlarmItem(hour: 7, minute: 0, weekdays: [.monday], label: "o1", sound: .bell, isEnabled: false, group: .office),
        ])
        let store = AlarmStore(defaults: defaults)
        try await store.setCommuteWeekdays(AlarmWeekday.weekdays, for: .office)
        #expect(store.commuteWeekdays(for: .home).isEmpty)

        // 울리지 않는 하위 그룹에 추가한 알람은 AlarmKit 에 등록하지 않고 목록에만 남는다.
        try await store.add(home)
        let stored = try #require(store.items.first { $0.id == home.id })
        #expect(stored.isEnabled)
        #expect(!store.rings(stored))
        #expect(store.items.first { $0.group == .office }?.weekdays == AlarmWeekday.weekdays)
    }
}
