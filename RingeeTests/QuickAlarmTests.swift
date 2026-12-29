import AlarmKit
import Foundation
import Testing
@testable import Ringee

/// 빠른 알람 (#67)
struct QuickAlarmTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute, second: second))!
    }

    // MARK: - 울릴 시점

    @Test func fireDateKeepsSeconds() {
        let alarm = QuickAlarm(minutes: 10, after: date(28, 9, 41, 37))
        #expect(alarm.fireDate == date(28, 9, 51, 37))
    }

    @Test func optionsMatchDesign() {
        #expect(QuickAlarm.minuteOptions.map(QuickAlarm.durationText) == ["5분", "10분", "20분", "30분", "1시간"])
    }

    /// 23:55 에 누른 5분(0:00) · 10분(0:05) 은 23:58 보다 늦게 울린다.
    @Test func sortsByFireDateAcrossMidnight() {
        let beforeMidnight = QuickAlarm(fireDate: date(28, 23, 58))
        let midnight = QuickAlarm(minutes: 5, after: date(28, 23, 55))
        let afterMidnight = QuickAlarm(minutes: 10, after: date(28, 23, 55))
        #expect(QuickAlarm.sorted([afterMidnight, beforeMidnight, midnight]) == [beforeMidnight, midnight, afterMidnight])
    }

    // MARK: - 문구

    @Test func remainingTextRightAfterTap() {
        // 초의 소수점이 있어도 누른 순간에는 고른 시간이 그대로 보인다.
        let now = date(28, 9, 41, 37).addingTimeInterval(0.123456)
        let texts = QuickAlarm.minuteOptions.map { QuickAlarm(minutes: $0, after: now).remainingText(now: now) }
        #expect(texts == ["5분 뒤 울림", "10분 뒤 울림", "20분 뒤 울림", "30분 뒤 울림", "1시간 뒤 울림"])
    }

    @Test func remainingTextRoundsUpToMinutes() {
        let now = date(28, 9, 41, 37)
        let alarm = QuickAlarm(minutes: 10, after: now)
        #expect(alarm.remainingText(now: now.addingTimeInterval(1)) == "10분 뒤 울림")
        #expect(alarm.remainingText(now: now.addingTimeInterval(59)) == "10분 뒤 울림")
        #expect(alarm.remainingText(now: now.addingTimeInterval(60)) == "9분 뒤 울림")
        #expect(alarm.remainingText(now: now.addingTimeInterval(599)) == "1분 뒤 울림")
        #expect(alarm.remainingText(now: now.addingTimeInterval(601)) == "1분 뒤 울림")
        // 기기 시계를 뒤로 돌린 경우
        #expect(alarm.remainingText(now: now.addingTimeInterval(-55 * 60)) == "1시간 5분 뒤 울림")
    }

    /// 화면은 `remainingTextStart` 부터 1분마다 다시 그린다. 그 순간마다 남은 시간이 정확히 N분이어야 한다.
    @Test func remainingTextStartAlignsWithMinuteChanges() {
        let now = date(28, 9, 41, 37).addingTimeInterval(0.123456)
        let alarm = QuickAlarm(minutes: 10, after: now)
        #expect(alarm.remainingTextStart <= now)
        let texts = (50...59).map { alarm.remainingText(now: alarm.remainingTextStart.addingTimeInterval(Double($0) * 60)) }
        #expect(texts == (1...10).reversed().map { "\($0)분 뒤 울림" })
    }

    @Test func registeredAnnouncement() {
        func text(_ hour: Int, _ minute: Int) -> String {
            QuickAlarm(fireDate: date(28, hour, minute, 30)).registeredAnnouncement(calendar: calendar)
        }
        #expect(text(9, 51) == "오전 9시 51분 알람 등록됨")
        #expect(text(13, 0) == "오후 1시 알람 등록됨")
        #expect(text(0, 5) == "오전 12시 5분 알람 등록됨")
        #expect(text(12, 5) == "오후 12시 5분 알람 등록됨")
    }

    // MARK: - 울림 · 삭제 판단

    @Test func onlyMissingAlarmsAreFinished() {
        let now = date(28, 9, 0)
        let scheduled = QuickAlarm(minutes: 5, after: now)
        let alerting = QuickAlarm(minutes: 10, after: now)
        let missing = QuickAlarm(minutes: 20, after: now)
        let snoozing = QuickAlarm(fireDate: now.addingTimeInterval(-60))
        let stopped = QuickAlarm(fireDate: now.addingTimeInterval(-60))
        let ids = AlarmStore.finishedQuickAlarmIDs(
            in: [scheduled, alerting, missing, snoozing, stopped],
            states: [scheduled.id: .scheduled, alerting.id: .alerting, snoozing.id: .countdown],
            unconfirmedIDs: [],
            now: now
        )
        #expect(ids == [missing.id, stopped.id])
    }

    @Test func subtitleShowsAlarmState() {
        let now = date(28, 9, 0)
        let alarm = QuickAlarm(minutes: 5, after: now)
        #expect(alarm.subtitle(state: nil, now: now) == "5분 뒤 울림")
        #expect(alarm.subtitle(state: .scheduled, now: now) == "5분 뒤 울림")
        #expect(alarm.subtitle(state: .alerting, now: alarm.fireDate) == "울리는 중")
        #expect(alarm.subtitle(state: .countdown, now: alarm.fireDate) == "5분 간격 다시 알림 대기 중")
    }

    /// 등록 중인 알람은 AlarmKit 목록에 없어도 남기고, 시점이 지나면 지운다.
    @Test func registeringAlarmIsNotFinished() {
        let now = date(28, 9, 0)
        let alarm = QuickAlarm(minutes: 5, after: now)
        func finished(states: [UUID: Alarm.State], now: Date) -> Set<UUID> {
            AlarmStore.finishedQuickAlarmIDs(in: [alarm], states: states, unconfirmedIDs: [alarm.id], now: now)
        }
        #expect(finished(states: [:], now: now).isEmpty)
        #expect(finished(states: [alarm.id: .alerting], now: alarm.fireDate).isEmpty)
        #expect(finished(states: [:], now: alarm.fireDate) == [alarm.id])
    }

    @Test func withoutAlarmStatesOnlyPastAlarmsAreFinished() {
        let now = date(28, 9, 0)
        let past = QuickAlarm(fireDate: date(28, 8, 59, 59))
        let future = QuickAlarm(minutes: 5, after: now)
        let ids = AlarmStore.finishedQuickAlarmIDs(in: [past, future], states: nil, unconfirmedIDs: [], now: now)
        #expect(ids == [past.id])
    }

    // MARK: - 저장

    @Test func roundTrips() throws {
        let alarm = QuickAlarm(minutes: 10, after: date(28, 9, 41, 37).addingTimeInterval(0.123456))
        let decoded = try JSONDecoder().decode(QuickAlarm.self, from: JSONEncoder().encode(alarm))
        #expect(decoded == alarm)
    }

    @Test func soundRoundTrips() throws {
        let alarm = QuickAlarm(minutes: 10, after: date(28, 9, 41), sound: .custom(UUID()))
        let decoded = try JSONDecoder().decode(QuickAlarm.self, from: JSONEncoder().encode(alarm))
        #expect(decoded == alarm)
    }

    /// 1.1.0 이 저장한 빠른 알람에는 사운드가 없다. 기본 사운드로 읽는다. (#73)
    @Test func reads1_1_0Data() throws {
        let id = UUID()
        let json = #"[{"id":"\#(id.uuidString)","fireDate":820000000.25}]"#
        let decoded = try JSONDecoder().decode([QuickAlarm].self, from: Data(json.utf8))
        #expect(decoded == [QuickAlarm(id: id, fireDate: Date(timeIntervalSinceReferenceDate: 820_000_000.25))])
        #expect(decoded.first?.sound == .systemDefault)
    }
}

/// AlarmKit 권한이 있든 없든 같은 저장소 동작.
/// (권한이 있으면 AlarmKit 에 없는 미래 알람도 지워지므로, 그 판단은 `finishedQuickAlarmIDs` 로 확인한다.)
@MainActor
struct AlarmStoreQuickAlarmTests {
    private func makeDefaults() throws -> UserDefaults {
        let suite = "RingeeTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private func savedQuickAlarms(_ defaults: UserDefaults) throws -> [QuickAlarm] {
        try JSONDecoder().decode([QuickAlarm].self, from: #require(defaults.data(forKey: "ringee.quickAlarms")))
    }

    /// 앱이 꺼져 있는 동안 울린 빠른 알람은 다음 실행 때 지운다. 일반 "반복 안 함" 알람은 그대로 남는다.
    @Test func removesPastQuickAlarmsOnLaunch() throws {
        let defaults = try makeDefaults()
        let past = [QuickAlarm(fireDate: .now.addingTimeInterval(-60)), QuickAlarm(fireDate: .now.addingTimeInterval(-3600))]
        let oneTime = AlarmItem(hour: 7, minute: 0, weekdays: [], label: "기상", sound: .bell, isEnabled: false)
        defaults.set(try JSONEncoder().encode(past), forKey: "ringee.quickAlarms")
        defaults.set(try JSONEncoder().encode([oneTime]), forKey: "ringee.alarmItems")

        let store = AlarmStore(defaults: defaults)
        #expect(store.quickAlarms.isEmpty)
        #expect(try savedQuickAlarms(defaults).isEmpty)
        #expect(store.items == [oneTime])
    }

    /// 1.0.0 이 저장한 데이터에는 빠른 알람이 없다. 기존 알람은 그대로 읽고 빠른 알람은 비어 있다.
    @Test func reads1_0_0Data() throws {
        let defaults = try makeDefaults()
        let json = """
        [{"id":"\(UUID().uuidString)","hour":7,"minute":30,"weekdays":[2,3],"snoozeEnabled":true,"snoozeMinutes":9,\
        "label":"출발 준비","sound":"morning","isEnabled":false,"group":"office","oneTime":false},
        {"id":"\(UUID().uuidString)","hour":13,"minute":30,"weekdays":[],"snoozeEnabled":false,"snoozeMinutes":9,\
        "label":"점심 약속","sound":"chime","isEnabled":false,"group":"general","oneTime":true}]
        """
        defaults.set(Data(json.utf8), forKey: "ringee.alarmItems")

        let store = AlarmStore(defaults: defaults)
        #expect(store.items.map(\.label) == ["출발 준비", "점심 약속"])
        #expect(store.items.map(\.group) == [.office, .general])
        #expect(store.items.last?.isOneTime == true)
        #expect(store.quickAlarms.isEmpty)
    }
}

/// 빠른 알람 사운드 설정 (#73)
@MainActor
struct QuickAlarmSoundTests {
    private static let soundKey = "ringee.quickAlarmSound"
    private static let alarmsKey = "ringee.quickAlarms"

    private func makeDefaults() throws -> UserDefaults {
        let suite = "RingeeTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    /// `Library/Sounds` 에 내 사운드 파일을 만들어 `body` 를 실행하고 지운다.
    private func withCustomSound(_ body: (AlarmSound, URL) async throws -> Void) async throws {
        let sound = AlarmSound.custom(UUID())
        let url = try #require(sound.fileURL)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([0]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        try await body(sound, url)
    }

    @Test func defaultsToSystemSound() throws {
        #expect(AlarmStore(defaults: try makeDefaults()).quickAlarmSound == .systemDefault)
    }

    @Test func unknownSavedValueFallsBackToDefault() throws {
        let defaults = try makeDefaults()
        defaults.set("siren", forKey: Self.soundKey)
        #expect(AlarmStore(defaults: defaults).quickAlarmSound == .systemDefault)
    }

    @Test func remembersChosenSound() async throws {
        let defaults = try makeDefaults()
        AlarmStore(defaults: defaults).setQuickAlarmSound(.chime)
        #expect(AlarmStore(defaults: defaults).quickAlarmSound == .chime)

        try await withCustomSound { sound, _ in
            AlarmStore(defaults: defaults).setQuickAlarmSound(sound)
            #expect(AlarmStore(defaults: defaults).quickAlarmSound == sound)
        }
    }

    @Test func missingFileFallsBackToDefault() async throws {
        let defaults = try makeDefaults()
        try await withCustomSound { sound, url in
            let store = AlarmStore(defaults: defaults)
            store.setQuickAlarmSound(sound)
            try FileManager.default.removeItem(at: url)
            #expect(store.quickAlarmSound == .systemDefault)
            #expect(AlarmStore(defaults: defaults).quickAlarmSound == .systemDefault)
        }
    }

    @Test func deletingSoundResetsSetting() async throws {
        let defaults = try makeDefaults()
        try await withCustomSound { sound, _ in
            let store = AlarmStore(defaults: defaults)
            store.setQuickAlarmSound(sound)
            await store.replaceSound(.custom(UUID()), with: .systemDefault)
            #expect(store.quickAlarmSound == sound)

            await store.replaceSound(sound, with: .systemDefault)
            #expect(store.quickAlarmSound == .systemDefault)
            #expect(defaults.string(forKey: Self.soundKey) == "systemDefault")
        }
    }

    /// 설정을 바꿔도 등록된 알람의 사운드는 그대로고, 쓰던 내 사운드를 지우면 그 알람만 기본으로 바뀐다. 울릴 시점은 같다.
    @Test(.enabled("AlarmKit 권한이 있으면 등록되지 않은 알람은 저장소가 지운다") { AlarmManager.shared.authorizationState != .authorized })
    func registeredAlarmsKeepSoundUntilItIsDeleted() async throws {
        let defaults = try makeDefaults()
        let custom = AlarmSound.custom(UUID())
        let withCustom = QuickAlarm(minutes: 10, after: .now, sound: custom)
        let withBell = QuickAlarm(minutes: 20, after: .now, sound: .bell)
        defaults.set(try JSONEncoder().encode([withCustom, withBell]), forKey: Self.alarmsKey)
        let store = AlarmStore(defaults: defaults)

        store.setQuickAlarmSound(.morning)
        #expect(store.quickAlarms == [withCustom, withBell])

        await store.replaceSound(custom, with: .systemDefault)
        #expect(store.quickAlarms.map(\.sound) == [.systemDefault, .bell])
        #expect(store.quickAlarms.map(\.fireDate) == [withCustom.fireDate, withBell.fireDate])
        #expect(store.quickAlarmSound == .morning)
        #expect(AlarmStore(defaults: defaults).quickAlarms == store.quickAlarms)
    }
}
