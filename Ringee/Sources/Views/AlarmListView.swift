import AlarmKit
import SwiftUI

/// 등록된 알람 목록. 출근(사무실 · 재택) → 일반 그룹 순서로 보여 준다.
/// 오른쪽 위 + 메뉴에서 그룹을 골라 새 알람을 추가하고, 행을 누르면 편집한다.
struct AlarmListView: View {
    /// + 메뉴에서 고른 그룹으로 여는 추가 시트
    private struct AddRoute: Identifiable {
        let id = UUID()
        let group: AlarmGroup
    }

    @Environment(AlarmStore.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var addRoute: AddRoute?
    @State private var editingItem: AlarmItem?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Group {
                if store.authorizationState == .denied {
                    deniedView
                } else {
                    list
                }
            }
            .navigationTitle("알람")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    addMenu
                }
            }
            .sheet(item: $addRoute) { route in
                AlarmEditView(group: route.group, commuteSchedule: store.commuteSchedule)
            }
            .sheet(item: $editingItem) { item in
                AlarmEditView(editing: item, commuteSchedule: store.commuteSchedule)
            }
            .alert(
                "알람을 켜지 못했습니다",
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button("확인", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    /// 사무실 · 재택 · 일반 중 하나를 골라 추가 시트를 연다. 출근 그룹 사용 여부와 상관없이 항상 세 항목을 보여 준다.
    private var addMenu: some View {
        Menu {
            ForEach(AlarmGroup.allCases) { group in
                Button {
                    addRoute = AddRoute(group: group)
                } label: {
                    Label(group.title, systemImage: group.systemImage)
                }
                .accessibilityLabel("\(group.title) 알람 추가")
            }
        } label: {
            Image(systemName: "plus")
        }
        .accessibilityLabel("알람 추가")
        .buttonStyle(.glassProminent)
    }

    /// 출근 그룹은 알람이 없어도 하위 그룹(사무실 · 재택)을 항상 보여 주고, 일반 그룹은 알람이 있을 때만 보여 준다.
    private var list: some View {
        List {
            ForEach(AlarmGroup.commuteGroups) { group in
                Section {
                    groupRows(for: group)
                } header: {
                    VStack(alignment: .leading, spacing: 8) {
                        if group == AlarmGroup.commuteGroups.first {
                            GroupTitle(title: AlarmGroup.commuteTitle)
                        }
                        Text(group.caption(weekdays: store.commuteWeekdays(for: group)))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .textCase(nil)
                }
            }

            let generalItems = AlarmGroup.items(in: .general, from: store.items)
            if !generalItems.isEmpty {
                Section {
                    groupRows(for: .general)
                } header: {
                    GroupTitle(title: AlarmGroup.general.title)
                        .textCase(nil)
                }
            }
        }
    }

    @ViewBuilder
    private func groupRows(for group: AlarmGroup) -> some View {
        let items = AlarmGroup.items(in: group, from: store.items)
        if items.isEmpty {
            EmptyGroupRow(group: group)
        } else {
            ForEach(items) { item in
                AlarmRow(item: item, isEnabled: enabledBinding(for: item)) {
                    editingItem = item
                }
            }
            .onDelete { offsets in
                offsets.map { items[$0] }.forEach(store.delete)
            }
        }
    }

    /// 토글을 바꾸면 AlarmKit 등록 · 취소를 함께 처리한다.
    private func enabledBinding(for item: AlarmItem) -> Binding<Bool> {
        Binding(
            get: { item.isEnabled },
            set: { enabled in
                Task {
                    do {
                        try await store.setEnabled(item, enabled)
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
            }
        )
    }

    private var deniedView: some View {
        ContentUnavailableView {
            Label("알람 권한 꺼짐", systemImage: "alarm.waves.left.and.right")
        } description: {
            Text("설정에서 Ringee 의 알람 권한을 허용해야 알람이 울립니다.")
        } actions: {
            Button("설정 열기") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    openURL(url)
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
        }
    }
}

/// 알람 한 줄. 텍스트 영역을 누르면 편집하고, 오른쪽 토글로 켜고 끈다. 꺼진 알람은 텍스트를 흐리게 보여 준다.
private struct AlarmRow: View {
    let item: AlarmItem
    @Binding var isEnabled: Bool
    let onTap: () -> Void

    var body: some View {
        HStack {
            Button(action: onTap) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.timeOfDay, format: .dateTime.hour().minute())
                        .font(.system(size: 48, weight: .light))
                        .monospacedDigit()
                    Text(item.listSubtitle)
                        .font(.subheadline)
                    Label(item.sound.title, systemImage: "music.note")
                        .font(.footnote)
                        .foregroundStyle(isEnabled ? .secondary : .tertiary)
                }
                .foregroundStyle(isEnabled ? .primary : .secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            Toggle("알람 켜기", isOn: $isEnabled)
                .labelsHidden()
        }
        .padding(.vertical, 4)
    }
}

/// 그룹 제목 ("출근" · "일반")
private struct GroupTitle: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.title2.bold())
            .foregroundStyle(.primary)
            .accessibilityAddTraits(.isHeader)
    }
}

/// 알람이 없는 하위 그룹에 보여 주는 안내 행
private struct EmptyGroupRow: View {
    let group: AlarmGroup

    var body: some View {
        ContentUnavailableView {
            Label("알람 없음", systemImage: group.systemImage)
        } description: {
            Text("오른쪽 위 + 버튼으로 \(group.title) 알람을 추가해 보세요.")
        }
        .padding(.vertical, -12)
    }
}

#Preview {
    AlarmListView()
        .environment(AlarmStore())
}
