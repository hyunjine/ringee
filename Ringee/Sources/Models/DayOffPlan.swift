import Foundation

/// 쉬는 날이 걸린 출근 알람을 AlarmKit 에 어떻게 등록할지 (#82).
///
/// AlarmKit 의 매주 반복에는 특정 날짜만 빼는 기능이 없다. 그래서 쉬는 날이 걸린 요일은 매주 반복에서 빼고,
/// 그 요일의 울릴 날짜들을 하나씩 고정 알람(다리 알람)으로 등록한다. 쉬는 날은 그 목록에서 빠진다.
/// 쉬는 날이 지나고 앱이 실행되면 그 요일은 다시 매주 반복으로 돌아가고 다리 알람은 취소된다.
/// 앱이 실행되지 않아도 마지막 쉬는 날 뒤 `bridgeWeeks` 주 동안은 다리 알람이 울린다.
nonisolated struct DayOffPlan: Equatable, Sendable {
    /// 매주 반복으로 등록할 요일. 비어 있으면 매주 반복 알람은 등록하지 않는다.
    var weeklyDays: Set<AlarmWeekday>
    /// 고정 알람으로 등록할 시점 (이른 순)
    var fixedDates: [Date]
    /// 요일마다 마지막 다리 알람. 이 뒤로는 앱을 열어야 그 요일 알람이 울리므로, 울릴 때 안내를 보여 준다.
    var lastDates: Set<Date>

    /// 이 일수 안의 쉬는 날만 지금 반영한다. 더 먼 쉬는 날은 이 범위에 들어온 뒤 앱이 실행될 때 반영된다.
    /// 말일 저녁에 다음 달 전체를 지정해도 모두 반영되도록 5주로 둔다.
    static let horizonDays = 35
    /// 마지막 쉬는 날 뒤에 다리 알람을 이어 둘 주 수
    static let bridgeWeeks = 4

    /// 쉬는 날의 영향을 받지 않는 등록
    static func weekly(_ days: Set<AlarmWeekday>) -> DayOffPlan {
        DayOffPlan(weeklyDays: days, fixedDates: [], lastDates: [])
    }

    static func make(
        hour: Int,
        minute: Int,
        weekdays: Set<AlarmWeekday>,
        daysOff: Set<CalendarDay>,
        now: Date,
        calendar: Calendar = .current,
        horizonDays: Int = DayOffPlan.horizonDays,
        bridgeWeeks: Int = DayOffPlan.bridgeWeeks
    ) -> DayOffPlan {
        let today = CalendarDay(now, calendar: calendar)
        let horizonEnd = today.adding(days: horizonDays, calendar: calendar)
        func fireDate(_ day: CalendarDay) -> Date { day.date(hour: hour, minute: minute, calendar: calendar) }

        var plan = DayOffPlan.weekly([])
        for weekday in weekdays {
            // 아직 울릴 시점이 지나지 않은 쉬는 날만 건너뛸 일이 있다.
            let upcoming = daysOff.filter {
                $0 <= horizonEnd && $0.weekday(calendar: calendar) == weekday && fireDate($0) > now
            }
            guard let last = upcoming.max() else {
                plan.weeklyDays.insert(weekday)
                continue
            }
            let end = last.adding(days: 7 * bridgeWeeks, calendar: calendar)
            var day = today
            while day.weekday(calendar: calendar) != weekday { day = day.adding(days: 1, calendar: calendar) }
            var dates: [Date] = []
            while day <= end {
                if !daysOff.contains(day), fireDate(day) > now { dates.append(fireDate(day)) }
                day = day.adding(days: 7, calendar: calendar)
            }
            plan.fixedDates += dates
            if let lastDate = dates.last { plan.lastDates.insert(lastDate) }
        }
        plan.fixedDates.sort()
        return plan
    }
}
