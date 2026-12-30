import Foundation
import Testing
@testable import Ringee

private var seoul: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
    return calendar
}

private func day(_ month: Int, _ day: Int, _ year: Int = 2027) -> CalendarDay { CalendarDay(year: year, month: month, day: day) }

struct CalendarDayTests {
    @Test func keyRoundTrips() throws {
        #expect(day(5, 5).key == "2027-05-05")
        #expect(CalendarDay(key: "2027-05-05") == day(5, 5))
        #expect(CalendarDay(key: "2027-02-30") == nil)
        #expect(CalendarDay(key: "어린이날") == nil)
        #expect(CalendarDay(locdate: 20270513) == day(5, 13))
        let data = try JSONEncoder().encode([day(5, 5)])
        #expect(String(data: data, encoding: .utf8) == "[\"2027-05-05\"]")
        #expect(try JSONDecoder().decode([CalendarDay].self, from: data) == [day(5, 5)])
    }

    @Test func weekdayAndArithmetic() {
        #expect(day(5, 5).weekday(calendar: seoul) == .wednesday)
        #expect(day(5, 31).adding(days: 1, calendar: seoul) == day(6, 1))
        #expect(day(1, 1).adding(days: -1, calendar: seoul) == day(12, 31, 2026))
        #expect(day(5, 5) < day(5, 13))
        #expect(day(5, 5).text(calendar: seoul) == "5월 5일 (수)")
        #expect(day(5, 5).spokenText(calendar: seoul) == "5월 5일 수요일")
    }

    /// 시간대가 달라도 같은 달력 날짜다.
    @Test func dayDoesNotDependOnTimeZone() {
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = TimeZone(identifier: "America/New_York")!
        let lateNight = day(5, 5).date(hour: 23, minute: 30, calendar: seoul)
        #expect(CalendarDay(lateNight, calendar: seoul) == day(5, 5))
        #expect(day(5, 5).date(hour: 7, calendar: newYork) != day(5, 5).date(hour: 7, calendar: seoul))
        #expect(CalendarDay(day(5, 5).date(hour: 7, calendar: newYork), calendar: newYork) == day(5, 5))
    }

    @Test func monthGrid() {
        let may = CalendarMonth(year: 2027, month: 5)
        let weeks = may.weeks(calendar: seoul)
        #expect(weeks.count == 6)
        #expect(weeks[0] == [nil, nil, nil, nil, nil, nil, day(5, 1)])
        #expect(weeks[5] == [day(5, 30), day(5, 31), nil, nil, nil, nil, nil])
        #expect(CalendarMonth(year: 2027, month: 2).weeks(calendar: seoul).count == 5)
        #expect(may.adding(months: 8) == CalendarMonth(year: 2028, month: 1))
        #expect(CalendarMonth(year: 2027, month: 1).adding(months: -1) == CalendarMonth(year: 2026, month: 12))
        #expect(may.title == "2027년 5월")
        #expect(CalendarMonth(year: 2028, month: 2).lastDay == day(2, 29, 2028))
    }

    /// 달력 높이를 6주로 고정하므로 어느 달도 그보다 길지 않아야 한다.
    @Test func monthsFitSixWeeks() {
        let counts = Set((0..<240).map { CalendarMonth(year: 2026, month: 1).adding(months: $0).weeks(calendar: seoul).count })
        #expect(counts == [4, 5, 6]) // 2026년 2월은 4주
        #expect(counts.max() == CalendarMonth.maxWeeks)
    }

    /// 지정한 날 목록은 올해가 아닐 때만 연도를 붙인다.
    @Test func textShowsOtherYears() {
        let next = CalendarDay(year: 2027, month: 1, day: 1), this = CalendarDay(year: 2026, month: 12, day: 31)
        #expect(next.text(currentYear: 2026, calendar: seoul) == "2027년 1월 1일 (금)")
        #expect(next.text(currentYear: 2027, calendar: seoul) == "1월 1일 (금)")
        #expect(next.spokenText(currentYear: 2026, calendar: seoul) == "2027년 1월 1일 금요일")
        #expect(this.spokenText(currentYear: 2026, calendar: seoul) == "12월 31일 목요일")
        #expect([next, this].sorted() == [this, next])
    }
}

struct DayOffPlanTests {
    /// 2027-05-03 (월) 06:00
    private let now = day(5, 3).date(hour: 6, calendar: seoul)

    private func plan(_ weekdays: Set<AlarmWeekday>, _ daysOff: Set<CalendarDay>, now: Date? = nil) -> DayOffPlan {
        DayOffPlan.make(hour: 7, minute: 0, weekdays: weekdays, daysOff: daysOff, now: now ?? self.now, calendar: seoul)
    }

    private func at(_ month: Int, _ d: Int) -> Date { day(month, d).date(hour: 7, calendar: seoul) }

    @Test func withoutDaysOffEverythingIsWeekly() {
        #expect(plan([.monday, .wednesday], []) == .weekly([.monday, .wednesday]))
        // 요일이 다른 쉬는 날은 상관없다.
        #expect(plan([.monday, .wednesday], [day(5, 6)]) == .weekly([.monday, .wednesday]))
    }

    @Test func dayOffReplacesWeekdayWithBridges() {
        let result = plan([.monday, .wednesday], [day(5, 5)])
        #expect(result.weeklyDays == [.monday])
        #expect(result.fixedDates == [at(5, 12), at(5, 19), at(5, 26), at(6, 2)])
        #expect(result.lastDates == [at(6, 2)])
    }

    /// 쉬는 날 전의 같은 요일도 고정 알람이 잇는다.
    @Test func bridgesBeforeTheDayOff() {
        let result = plan([.wednesday], [day(5, 19)])
        #expect(result.weeklyDays.isEmpty)
        #expect(result.fixedDates == [at(5, 5), at(5, 12), at(5, 26), at(6, 2), at(6, 9), at(6, 16)])
    }

    @Test func severalDaysOffOnOneWeekday() {
        let result = plan([.wednesday], [day(5, 5), day(5, 19)])
        #expect(result.fixedDates == [at(5, 12), at(5, 26), at(6, 2), at(6, 9), at(6, 16)])
        #expect(result.lastDates == [at(6, 16)])
    }

    @Test func eachWeekdayHasItsOwnLastBridge() {
        let result = plan([.monday, .wednesday, .thursday], [day(5, 5), day(5, 6)])
        #expect(result.weeklyDays == [.monday])
        #expect(result.fixedDates.count == 8)
        #expect(result.lastDates == [at(6, 2), at(6, 3)])
    }

    /// 5주보다 먼 쉬는 날은 아직 반영하지 않고, 다리 알람이 닿는 날이면 그날만 뺀다.
    @Test func farDaysOffWaitForTheHorizon() {
        #expect(plan([.wednesday], [day(6, 16)]) == .weekly([.wednesday]))
        let result = plan([.wednesday], [day(5, 5), day(6, 2)])
        #expect(result.fixedDates == [at(5, 12), at(5, 19), at(5, 26), at(6, 9), at(6, 16), at(6, 23), at(6, 30)])
        // 범위 밖의 쉬는 날도 다리 알람으로는 등록하지 않는다.
        #expect(!plan([.wednesday], [day(5, 5), day(6, 9)], now: now).fixedDates.contains(at(6, 9)))
    }

    /// 오늘이 쉬는 날이면 알람 시각 전에는 건너뛰고, 지난 뒤에는 매주 반복으로 돌아간다.
    @Test func todayBeforeAndAfterTheAlarm() {
        let before = plan([.monday], [day(5, 3)])
        #expect(before.weeklyDays.isEmpty)
        #expect(before.fixedDates == [at(5, 10), at(5, 17), at(5, 24), at(5, 31)])
        let exactly = plan([.monday], [day(5, 3)], now: at(5, 3))
        #expect(exactly == .weekly([.monday]))
        #expect(plan([.monday], [day(5, 3)], now: day(5, 3).date(hour: 23, minute: 59, calendar: seoul)) == .weekly([.monday]))
    }

    /// 자정을 넘긴 직후에도 그날의 알람을 건너뛴다.
    @Test func justAfterMidnight() {
        let midnight = day(5, 5).date(hour: 0, minute: 0, calendar: seoul).addingTimeInterval(1)
        let result = plan([.wednesday], [day(5, 5)], now: midnight)
        #expect(result.weeklyDays.isEmpty)
        #expect(result.fixedDates.first == at(5, 12))
    }

    /// 오늘 알람이 아직 안 울렸으면 오늘 것도 다리 알람이 잇는다.
    @Test func todayIsBridgedWhenStillAhead() {
        let result = plan([.monday], [day(5, 10)])
        #expect(result.fixedDates.first == at(5, 3))
        #expect(plan([.monday], [day(5, 10)], now: at(5, 3)).fixedDates.first == at(5, 17))
    }
}

struct HolidayAPITests {
    private func body(_ items: String, code: String = "00") -> Data {
        Data(#"{"response":{"header":{"resultCode":"\#(code)","resultMsg":"NORMAL SERVICE."},"body":{"items":\#(items),"numOfRows":50,"pageNo":1,"totalCount":0}}}"#.utf8)
    }

    @Test func parsesArray() throws {
        let data = body(#"{"item":[{"dateKind":"01","dateName":"어린이날","isHoliday":"Y","locdate":20270505,"seq":1},{"dateKind":"01","dateName":"노동절","isHoliday":"Y","locdate":20270501,"seq":1},{"dateKind":"01","dateName":"기념일","isHoliday":"N","locdate":20270508,"seq":1}]}"#)
        #expect(try HolidayAPI.parse(data) == [
            Holiday(day: CalendarDay(year: 2027, month: 5, day: 1), name: "노동절"),
            Holiday(day: CalendarDay(year: 2027, month: 5, day: 5), name: "어린이날"),
        ])
    }

    @Test func parsesSingleObjectAndEmpty() throws {
        let single = body(#"{"item":{"dateKind":"01","dateName":"삼일절","isHoliday":"Y","locdate":"20270301","seq":1}}"#)
        #expect(try HolidayAPI.parse(single) == [Holiday(day: CalendarDay(year: 2027, month: 3, day: 1), name: "삼일절")])
        #expect(try HolidayAPI.parse(body(#""""#)).isEmpty)
    }

    @Test func errorsAreNotEmptyResults() {
        #expect(throws: HolidayAPI.HolidayError.api(code: "30")) { try HolidayAPI.parse(body(#""""#, code: "30")) }
        let xml = Data("<OpenAPI_ServiceResponse><cmmMsgHeader><returnReasonCode>30</returnReasonCode></cmmMsgHeader></OpenAPI_ServiceResponse>".utf8)
        #expect(throws: HolidayAPI.HolidayError.badResponse) { try HolidayAPI.parse(xml) }
        #expect(throws: HolidayAPI.HolidayError.badResponse) { try HolidayAPI.parse(Data("Unauthorized".utf8)) }
    }

    /// 인코딩된 키는 그대로, 디코딩 키는 + / = 까지 인코딩한다.
    @Test func serviceKeyIsEncodedOnce() throws {
        #expect(HolidayAPI.encodedKey("ab%2Bcd%3D%3D") == "ab%2Bcd%3D%3D")
        #expect(HolidayAPI.encodedKey("ab+c/d==") == "ab%2Bc%2Fd%3D%3D")
        let url = try #require(HolidayAPI.url(for: CalendarMonth(year: 2027, month: 5), serviceKey: "ab%2Bcd%3D%3D"))
        #expect(url.absoluteString == "https://apis.data.go.kr/B090041/openapi/service/SpcdeInfoService/getRestDeInfo?serviceKey=ab%2Bcd%3D%3D&solYear=2027&solMonth=05&numOfRows=50&pageNo=1&_type=json")
    }

    @Test func missingKeyFails() async {
        await #expect(throws: HolidayAPI.HolidayError.missingKey) { try await HolidayAPI.fetch(CalendarMonth(year: 2027, month: 5), serviceKey: nil) }
    }
}

@MainActor
struct HolidayStoreTests {
    private func defaults() throws -> UserDefaults {
        let suite = "RingeeTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private let may = CalendarMonth(year: 2027, month: 5)
    private let childrensDay = Holiday(day: CalendarDay(year: 2027, month: 5, day: 5), name: "어린이날")

    @Test func cachesAndKeepsCacheOnFailure() async throws {
        let defaults = try defaults()
        let store = HolidayStore(defaults: defaults) { [childrensDay] _ in [childrensDay] }
        #expect(store.holidays(in: may) == nil)
        #expect(store.status(for: may) == .loading)
        await store.load(may)
        #expect(store.holidays(in: may) == [childrensDay])
        #expect(store.name(for: childrensDay.day) == "어린이날")
        #expect(store.name(for: CalendarDay(year: 2027, month: 5, day: 6)) == nil)

        let offline = HolidayStore(defaults: defaults) { _ in throw URLError(.notConnectedToInternet) }
        #expect(offline.holidays(in: may) == [childrensDay])
        await offline.load(may)
        #expect(offline.holidays(in: may) == [childrensDay])
    }

    @Test func failureWithoutCacheCanRetry() async throws {
        nonisolated(unsafe) var fails = true
        let store = HolidayStore(defaults: try defaults()) { [childrensDay] _ in
            if fails { throw URLError(.timedOut) }
            return [childrensDay]
        }
        await store.load(may)
        #expect(store.status(for: may) == .failed)
        #expect(store.holidays(in: may) == nil)
        fails = false
        await store.load(may, force: true)
        #expect(store.status(for: may) == .loaded)
        #expect(store.holidays(in: may) == [childrensDay])
    }
}

struct DayOffReminderTests {
    @Test func firesOnLastDayOfEachMonth() {
        let now = day(1, 15).date(hour: 9, calendar: seoul)
        let dates = DayOffReminderStore.fireDates(after: now, count: 13, calendar: seoul)
        #expect(dates.count == 13)
        #expect(dates[0].date == day(1, 31).date(hour: 20, calendar: seoul))
        #expect(dates[1].date == day(2, 28).date(hour: 20, calendar: seoul))
        #expect(dates[3].date == day(4, 30).date(hour: 20, calendar: seoul))
        #expect(dates[12].month == CalendarMonth(year: 2028, month: 1))
        #expect(DayOffReminderStore.fireDates(after: day(1, 1, 2028).date(calendar: seoul), count: 2, calendar: seoul)[1].date == day(2, 29, 2028).date(hour: 20, calendar: seoul))
    }

    /// 말일 20시가 지났으면 다음 달 말일부터다.
    @Test func skipsPassedTime() {
        let now = day(1, 31).date(hour: 20, calendar: seoul)
        #expect(DayOffReminderStore.fireDates(after: now, count: 1, calendar: seoul)[0].month == CalendarMonth(year: 2027, month: 2))
    }
}

struct DayOffNoticeTests {
    private let now = day(5, 4).date(hour: 9, calendar: seoul)

    @Test func todayComesFirst() throws {
        let notice = try #require(DayOffNotice(daysOff: [day(5, 4), day(5, 5)], now: now, calendar: seoul))
        #expect(notice.isToday)
        #expect(notice.title == "오늘은 쉬는 날")
        #expect(notice.subtitle(calendar: seoul) == "5월 4일 (화) 출근 알람이 울리지 않아요")
    }

    @Test func tomorrowWithHolidayName() throws {
        let notice = try #require(DayOffNotice(daysOff: [day(5, 5)], now: now, calendar: seoul) { $0 == day(5, 5) ? "어린이날" : nil })
        #expect(notice.title == "내일은 쉬는 날 · 어린이날")
        #expect(notice.accessibilityLabel(calendar: seoul) == "내일은 쉬는 날, 어린이날, 5월 5일 수요일, 출근 알람이 울리지 않아요")
    }

    @Test func nothingForLaterDays() {
        #expect(DayOffNotice(daysOff: [day(5, 6)], now: now, calendar: seoul) == nil)
        #expect(DayOffNotice(daysOff: [], now: now, calendar: seoul) == nil)
    }
}
