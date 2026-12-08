import SwiftUI

@main
struct RingeeApp: App {
    @State private var store = AlarmStore()

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(store)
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
                CookingPlaceholderView()
            }
        }
    }
}

/// 요리 탭 자리 표시. 요리 타이머 화면(#23)이 들어오면 교체한다.
private struct CookingPlaceholderView: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView(
                "준비 중",
                systemImage: "frying.pan",
                description: Text("요리 타이머가 곧 추가됩니다.")
            )
            .navigationTitle("요리")
        }
    }
}
