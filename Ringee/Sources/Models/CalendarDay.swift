import Foundation

/// 시간대와 무관한 달력 날짜 (연 · 월 · 일). 쉬는 날 · 공휴일을 이 값으로 저장하고 비교한다 (#82).
/// "2027-05-05" 문자열로 저장한다.
nonisolated struct CalendarDay: Hashable, Comparable, Codable, Sendable {
    let year: Int
    let month: Int
    let day: Int

    init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// `date` 가 `calendar` 에서 속한 날
    init(_ date: Date, calendar: Calendar = .current) {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: components.year ?? 0, month: components.month ?? 1, day: components.day ?? 1)
    }

    /// "2027-05-05" 형식. 형식이 다르거나 없는 날짜면 nil.
    init?(key: String) {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        self.init(validYear: parts[0], month: parts[1], day: parts[2])
    }

    /// 공휴일 API 의 `locdate` (20270505)
    init?(locdate: Int) {
        self.init(validYear: locdate / 10000, month: locdate / 100 % 100, day: locdate % 100)
    }

    /// 그레고리력에 실제로 있는 날짜만 만든다.
    init?(validYear year: Int, month: Int, day: Int) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard year > 0, (1...12).contains(month), day >= 1,
              let first = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let range = calendar.range(of: .day, in: .month, for: first), range.contains(day)
        else { return nil }
        self.init(year: year, month: month, day: day)
    }

    var key: String { String(format: "%04d-%02d-%02d", year, month, day) }

    static func < (lhs: CalendarDay, rhs: CalendarDay) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    /// 이 날의 `hour`:`minute` 시점. 기본은 0시.
    func date(hour: Int = 0, minute: Int = 0, calendar: Calendar = .current) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: 0)) ?? .distantPast
    }

    func weekday(calendar: Calendar = .current) -> AlarmWeekday {
        AlarmWeekday.of(date(hour: 12, calendar: calendar), calendar: calendar)
    }

    /// `days` 일 뒤(음수면 앞)의 날
    func adding(days: Int, calendar: Calendar = .current) -> CalendarDay {
        let noon = date(hour: 12, calendar: calendar)
        return CalendarDay(calendar.date(byAdding: .day, value: days, to: noon) ?? noon, calendar: calendar)
    }

    /// "5월 5일 (수)"
    func text(calendar: Calendar = .current) -> String {
        "\(month)월 \(day)일 (\(weekday(calendar: calendar).shortName))"
    }

    /// VoiceOver 용 "5월 5일 수요일"
    func spokenText(calendar: Calendar = .current) -> String {
        "\(month)월 \(day)일 \(weekday(calendar: calendar).shortName)요일"
    }

    /// 여러 달을 모아 보여 줄 때의 "1월 1일 (금)". `currentYear` 가 아니면 "2027년 1월 1일 (금)".
    func text(currentYear: Int, calendar: Calendar = .current) -> String {
        yearPrefix(currentYear) + text(calendar: calendar)
    }

    /// VoiceOver 용 "1월 1일 금요일". `currentYear` 가 아니면 연도를 붙인다.
    func spokenText(currentYear: Int, calendar: Calendar = .current) -> String {
        yearPrefix(currentYear) + spokenText(calendar: calendar)
    }

    private func yearPrefix(_ currentYear: Int) -> String {
        year == currentYear ? "" : "\(year)년 "
    }

    // MARK: - Codable

    init(from decoder: any Decoder) throws {
        let key = try decoder.singleValueContainer().decode(String.self)
        guard let day = CalendarDay(key: key) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "날짜 형식이 아니다: \(key)"))
        }
        self = day
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(key)
    }
}

/// 달력의 한 달
nonisolated struct CalendarMonth: Hashable, Comparable, Sendable {
    let year: Int
    let month: Int

    init(year: Int, month: Int) {
        self.year = year
        self.month = month
    }

    init(_ day: CalendarDay) {
        self.init(year: day.year, month: day.month)
    }

    static func < (lhs: CalendarMonth, rhs: CalendarMonth) -> Bool {
        (lhs.year, lhs.month) < (rhs.year, rhs.month)
    }

    var key: String { String(format: "%04d-%02d", year, month) }

    /// "2027년 5월"
    var title: String { "\(year)년 \(month)월" }

    func adding(months: Int) -> CalendarMonth {
        let index = year * 12 + (month - 1) + months
        return CalendarMonth(year: index / 12, month: index % 12 + 1)
    }

    /// 이 달의 날짜들
    func days(calendar: Calendar = .current) -> [CalendarDay] {
        let first = CalendarDay(year: year, month: month, day: 1)
        let count = calendar.range(of: .day, in: .month, for: first.date(hour: 12, calendar: calendar))?.count ?? 30
        return (1...count).map { CalendarDay(year: year, month: month, day: $0) }
    }

    var lastDay: CalendarDay { days(calendar: Calendar(identifier: .gregorian)).last ?? CalendarDay(year: year, month: month, day: 28) }

    /// 일요일부터 시작하는 주 단위 칸. 달 밖의 칸은 nil.
    func weeks(calendar: Calendar = .current) -> [[CalendarDay?]] {
        let days = days(calendar: calendar)
        let leading = (days.first?.weekday(calendar: calendar).rawValue ?? 1) - 1
        var cells: [CalendarDay?] = Array(repeating: nil, count: leading) + days
        while cells.count % 7 != 0 { cells.append(nil) }
        return stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<$0 + 7]) }
    }

    /// 달력에 나오는 가장 많은 주 수. 달을 넘겨도 높이가 바뀌지 않도록 모든 달을 이 높이로 그린다.
    static let maxWeeks = 6
}
