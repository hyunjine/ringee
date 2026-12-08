import SwiftUI

@main
struct RingeeApp: App {
    @State private var store = AlarmStore()
    @State private var cookingStore = CookingTimerStore()

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(store)
                .environment(cookingStore)
                .task { store.startObserving() }
        }
    }
}

/// 앱 루트 탭. 알람 · 요리 두 탭을 둔다.
private struct RootTabView: View {
    var body: some View {
        TabView {
            Tab("알람", systemImage: "alarm.fill") {
                AlarmListView()
            }
            Tab("요리", systemImage: "frying.pan.fill") {
                CookingListView()
            }
        }
    }
}
