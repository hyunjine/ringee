import SwiftUI

@main
struct RingeeApp: App {
    @State private var store = AlarmStore()
    @State private var cookingStore = Self.makeCookingStore()
    @State private var customSounds = CustomSoundStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(store)
                .environment(cookingStore)
                .environment(customSounds)
                .task { store.startObserving() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { store.refresh() }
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

    private var tabs: some View {
        TabView(selection: $selection) {
            Tab("알람", systemImage: "alarm.fill", value: 0) {
                AlarmListView()
            }
            Tab("요리", systemImage: "frying.pan.fill", value: 1) {
                CookingListView()
            }
        }
    }
}
