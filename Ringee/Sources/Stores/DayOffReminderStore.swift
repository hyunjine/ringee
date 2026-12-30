import Foundation
import Observation
import UserNotifications

/// 매월 말일 저녁의 「쉬는 날 지정」 알림 (#82).
/// 말일은 달마다 달라 반복 알림 하나로 만들 수 없어서, 앞으로 12개월 치를 하나씩 등록하고 앱이 실행될 때 채운다.
@Observable
final class DayOffReminderStore: NSObject, UNUserNotificationCenterDelegate {
    /// 알림을 눌러 쉬는 날 시트를 열어 달라는 요청. 화면이 열고 나서 nil 로 되돌린다.
    var requestedMonth: CalendarMonth?
    private(set) var isEnabled: Bool

    @ObservationIgnored private let defaults: UserDefaults
    private let enabledKey = "ringee.dayOffReminder.enabled"

    nonisolated static let reminderPrefix = "ringee.dayOffReminder."
    nonisolated static let bridgePrefix = "ringee.bridgeWarning."
    nonisolated static let monthKey = "ringee.dayOffMonth"
    nonisolated static let hour = 20
    nonisolated static let monthsAhead = 12

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isEnabled = defaults.bool(forKey: enabledKey)
        super.init()
    }

    /// 알림을 눌렀을 때 · 앱이 열려 있을 때의 표시를 받도록 연결한다. 앱을 시작할 때 한 번 부른다.
    func attach() {
        UNUserNotificationCenter.current().delegate = self
    }

    /// 알림을 보낼 시점들: `now` 뒤에 오는 각 달 마지막 날 20시, `count` 개.
    nonisolated static func fireDates(after now: Date, count: Int = monthsAhead, calendar: Calendar = .current) -> [(month: CalendarMonth, date: Date)] {
        var month = CalendarMonth(CalendarDay(now, calendar: calendar))
        var result: [(CalendarMonth, Date)] = []
        while result.count < count {
            let last = month.days(calendar: calendar).last ?? month.lastDay
            let date = last.date(hour: hour, calendar: calendar)
            if date > now { result.append((month, date)) }
            month = month.adding(months: 1)
        }
        return result
    }

    /// 켜거나 끈다. 처음 켤 때 알림 권한을 묻고, 허용하지 않으면 꺼진 채로 두고 false 를 돌려준다.
    @discardableResult
    func setEnabled(_ enabled: Bool) async -> Bool {
        let center = UNUserNotificationCenter.current()
        if enabled {
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            guard granted else {
                store(false)
                return false
            }
        }
        store(enabled)
        await refresh()
        return true
    }

    private func store(_ enabled: Bool) {
        isEnabled = enabled
        defaults.set(enabled, forKey: enabledKey)
    }

    /// 등록된 알림을 지금 설정에 맞춘다. 켜져 있으면 앞으로 12개월 치를 채우고, 꺼져 있거나 권한이 없으면 모두 지운다.
    func refresh(now: Date = .now, calendar: Calendar = .current) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(Self.reminderPrefix) }
        let settings = await center.notificationSettings()
        guard isEnabled, settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            if settings.authorizationStatus == .denied, isEnabled { store(false) }
            center.removePendingNotificationRequests(withIdentifiers: pending)
            return
        }
        let wanted = Self.fireDates(after: now, calendar: calendar)
        let wantedIDs = Set(wanted.map { Self.reminderPrefix + $0.month.key })
        center.removePendingNotificationRequests(withIdentifiers: pending.filter { !wantedIDs.contains($0) })
        for (month, date) in wanted where !pending.contains(Self.reminderPrefix + month.key) {
            let content = UNMutableNotificationContent()
            content.title = "쉬는 날 지정"
            content.body = "다음 달 공휴일 · 휴가를 지정해 주세요."
            content.sound = .default
            content.userInfo = [Self.monthKey: month.adding(months: 1).key]
            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            let request = UNNotificationRequest(
                identifier: Self.reminderPrefix + month.key,
                content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            )
            try? await center.add(request)
        }
    }

    /// 마지막 다리 알람이 울린 직후에, 앱을 열어야 그 요일 알람이 계속 울린다고 알린다.
    /// 알림 권한이 이미 있을 때만 등록한다 (이 때문에 권한을 묻지는 않는다). 앱이 열려 등록이 되돌아가면 지워진다.
    func setBridgeWarnings(_ dates: [Date], calendar: Calendar = .current) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(Self.bridgePrefix) }
        center.removePendingNotificationRequests(withIdentifiers: pending)
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else { return }
        for date in Set(dates) where date > .now {
            let content = UNMutableNotificationContent()
            content.title = "출근 알람을 확인해 주세요"
            content.body = "링링을 한 번 열어야 다음 주에도 이 요일의 출근 알람이 울려요."
            content.sound = .default
            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date.addingTimeInterval(60))
            let request = UNNotificationRequest(
                identifier: Self.bridgePrefix + String(Int(date.timeIntervalSince1970)),
                content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            )
            try? await center.add(request)
        }
    }

    // MARK: - UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        // 쉬는 날 지정 알림에만 열 달이 들어 있다.
        guard let monthKey = response.notification.request.content.userInfo[Self.monthKey] as? String else { return }
        await MainActor.run {
            let parts = monthKey.split(separator: "-").compactMap { Int($0) }
            requestedMonth = parts.count == 2 ? CalendarMonth(year: parts[0], month: parts[1]) : CalendarMonth(CalendarDay(.now)).adding(months: 1)
        }
    }
}
