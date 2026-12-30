import Foundation

/// 알람 목록 맨 위의 쉬는 날 안내 (#82). 오늘이나 내일이 쉬는 날일 때만 있고, 오늘이 먼저다.
nonisolated struct DayOffNotice: Equatable, Sendable {
    let day: CalendarDay
    let isToday: Bool
    /// 공휴일이면 그 이름
    let holidayName: String?

    init?(daysOff: Set<CalendarDay>, now: Date, calendar: Calendar = .current, holidayName: (CalendarDay) -> String? = { _ in nil }) {
        let today = CalendarDay(now, calendar: calendar)
        let tomorrow = today.adding(days: 1, calendar: calendar)
        if daysOff.contains(today) {
            day = today
            isToday = true
        } else if daysOff.contains(tomorrow) {
            day = tomorrow
            isToday = false
        } else {
            return nil
        }
        self.holidayName = holidayName(day)
    }

    /// "내일은 쉬는 날 · 어린이날"
    var title: String {
        let base = isToday ? "오늘은 쉬는 날" : "내일은 쉬는 날"
        return holidayName.map { "\(base) · \($0)" } ?? base
    }

    /// "5월 5일 (수) 출근 알람이 울리지 않아요"
    func subtitle(calendar: Calendar = .current) -> String {
        "\(day.text(calendar: calendar)) 출근 알람이 울리지 않아요"
    }

    /// "내일은 쉬는 날, 어린이날, 5월 5일 수요일, 출근 알람이 울리지 않아요"
    func accessibilityLabel(calendar: Calendar = .current) -> String {
        ([isToday ? "오늘은 쉬는 날" : "내일은 쉬는 날"] + [holidayName].compactMap { $0 }
            + [day.spokenText(calendar: calendar), "출근 알람이 울리지 않아요"]).joined(separator: ", ")
    }
}
