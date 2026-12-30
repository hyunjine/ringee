import SwiftUI

@main
struct RingeeApp: App {
    @State private var store = AlarmStore()
    @State private var cookingStore = Self.makeCookingStore()
    @State private var customSounds = CustomSoundStore()
    @State private var holidays = HolidayStore()
    @State private var reminder = DayOffReminderStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(store)
                .environment(cookingStore)
                .environment(customSounds)
                .environment(holidays)
                .environment(reminder)
                .task { store.startObserving() }
                .task {
                    reminder.attach()
                    await reminder.refresh()
                }
                .onChange(of: scenePhase) { _, phase in
                    guard phase == .active else { return }
                    store.refresh()
                    Task { await reminder.refresh() }
                }
                .onChange(of: store.bridgeWarningDates, initial: true) { _, dates in
                    Task { await reminder.setBridgeWarnings(dates) }
                }
        }
    }
}

/// 앱 루트 탭. 알람 · 요리 두 탭을 둔다.
private struct RootTabView: View {
    #if DEBUG
    /// `-cookingDesignCheck` 로 실행하면 요리 탭으로 시작한다.
    @State private var selection = UserDefaults.standard.string(forKey: "cookingDesignCheck") == nil ? 0 : 1
    #else
    @State private var selection = 0
    #endif

    var body: some View {
        #if DEBUG
        if let mode = UserDefaults.standard.string(forKey: "soundDesignCheck") {
            SoundDesignCheckView(mode: mode)
        } else {
            tabs
        }
        #else
        tabs
        #endif
    }

    @Environment(DayOffReminderStore.self) private var reminder

    private var tabs: some View {
        TabView(selection: $selection) {
            Tab("알람", systemImage: "alarm.fill", value: 0) {
                AlarmListView()
            }
            Tab("요리", systemImage: "frying.pan.fill", value: 1) {
                CookingListView()
            }
        }
        // 말일 알림을 누르면 알람 탭에서 쉬는 날 시트를 연다.
        .onChange(of: reminder.requestedMonth, initial: true) { _, month in
            if month != nil { selection = 0 }
        }
    }
}
