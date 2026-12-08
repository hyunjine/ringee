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
            .glassNavigationTitle("알람")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    addMenu
                }
                .sharedBackgroundVisibility(.hidden)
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
            // 디자인: 44pt 파란 Prominent 글래스 원 + 19pt Semibold plus.
            // Menu 에 `.buttonStyle(.glassProminent)` 를 주면 툴바가 라벨을 커스텀 뷰로 감싸 탭이 메뉴로 전달되지 않을 수 있어,
            // 버튼 스타일 없이 라벨에 직접 글래스를 그린다.
            Image(systemName: "plus")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .glassEffect(.regular.tint(.blue).interactive(), in: .circle)
                .contentShape(.circle)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("알람 추가")
    }

    /// 출근 그룹은 알람이 없어도 하위 그룹(사무실 · 재택)을 항상 보여 주고, 일반 그룹은 알람이 있을 때만 보여 준다.
    /// 간격은 디자인 `01 알람 목록` 기준: 그룹 제목 22pt Bold (높이 33pt), 하위 그룹 캡션 13pt (위아래 8pt),
    /// 하위 그룹 카드 사이 10pt, 출근 ↔ 일반 사이 20pt, 일반 제목 ↔ 카드 12pt.
    /// List 가 섹션 헤더에 더하는 여백을 빼고 시뮬레이터에서 픽셀로 맞춘 값이라 숫자가 디자인 값과 조금 다르다.
    private var list: some View {
        List {
            ForEach(AlarmGroup.commuteGroups) { group in
                Section {
                    groupRows(for: group)
                } header: {
                    VStack(alignment: .leading, spacing: 0) {
                        if group == AlarmGroup.commuteGroups.first {
                            GroupTitle(title: AlarmGroup.commuteTitle)
                        }
                        Text(group.caption(weekdays: store.commuteWeekdays(for: group)))
                            .font(.footnote)
                            // List 헤더에서 `.secondary` 는 더 옅게 그려져 디자인 Labels/Secondary (#3C3C43 60%) 를 직접 쓴다.
                            .foregroundStyle(Color(uiColor: .secondaryLabel))
                            .padding(.horizontal, 2)
                            .padding(.top, group == AlarmGroup.commuteGroups.first ? 8 : 5)
                            .padding(.bottom, 8)
                            .accessibilityLabel(group.accessibilityCaption(weekdays: store.commuteWeekdays(for: group)))
                    }
                    .sectionHeaderStyle()
                }
                .listSectionSpacing(group == AlarmGroup.commuteGroups.last ? 21 : 7)
            }

            let generalItems = AlarmGroup.items(in: .general, from: store.items)
            if !generalItems.isEmpty {
                Section {
                    groupRows(for: .general)
                } header: {
                    GroupTitle(title: AlarmGroup.general.title)
                        .padding(.bottom, 12)
                        .sectionHeaderStyle()
                }
            }
        }
        .listStyle(.insetGrouped)
        // 디자인 `List` 위 여백 0: 내비게이션 바 바로 아래에서 "출근" 제목이 시작한다.
        .contentMargins(.top, 3, for: .scrollContent)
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
        RingeeContentUnavailableView(
            "알람 권한 꺼짐",
            systemImage: "alarm.waves.left.and.right",
            description: "설정에서 Ringee 의 알람 권한을 허용해야 알람이 울립니다."
        ) {
            Button("설정 열기") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    openURL(url)
                }
            }
            .buttonStyle(.glassProminent)
            .font(.system(size: 17, weight: .medium))
        }
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
    }
}

/// 알람 한 줄 (디자인 `Ringee/Alarm Row`). 텍스트 영역을 누르면 편집하고, 오른쪽 토글로 켜고 끈다.
/// 시각 48pt Light · 부제 15pt (간격 10pt), 좌우 20pt · 위아래 12pt 여백. 꺼진 알람은 텍스트를 Labels/Secondary (#3C3C43 60%) 로 흐리게 보여 준다.
/// 버튼 안에서 `.secondary` 는 중립 회색(#7F7F7F)으로 그려져 디자인과 달라서 시스템 라벨 색을 직접 쓴다.
private struct AlarmRow: View {
    let item: AlarmItem
    @Binding var isEnabled: Bool
    let onTap: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onTap) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(item.timeOfDay, format: .dateTime.hour().minute())
                        .font(.system(size: 48, weight: .light))
                        .monospacedDigit()
                    Text(item.listSubtitle)
                        .font(.subheadline)
                        .frame(minHeight: 20) // Subheadline 줄 높이 20pt
                }
                .lineLimit(1)
                .foregroundStyle(Color(uiColor: isEnabled ? .label : .secondaryLabel))
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(isEnabled ? "켜짐" : "꺼짐")
            // 구분선은 행 텍스트 시작점(20pt)에 맞춘다 (디자인 `Ringee/List Separator`).
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }

            Toggle("알람 켜기", isOn: $isEnabled)
                .labelsHidden()
                .padding(.trailing, 2) // 시스템 토글이 디자인보다 2pt 오른쪽에 그려지는 것 보정
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .listRowInsets(EdgeInsets())
    }
}

/// 그룹 제목 ("출근" · "일반"). Title2 Bold, primary.
private struct GroupTitle: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.title2.bold())
            .foregroundStyle(Color(uiColor: .label))
            .frame(minHeight: 33, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

private extension View {
    /// List 섹션 헤더의 기본 들여쓰기 · 대문자 변환 · 색을 없애고, 카드 왼쪽 끝(16pt)에 맞춘다.
    func sectionHeaderStyle() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .textCase(nil)
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
    }
}

/// 알람이 없는 하위 그룹에 보여 주는 안내 (디자인 `Ringee/Content Unavailable`, 카드 없이 배경 위에 둔다).
private struct EmptyGroupRow: View {
    let group: AlarmGroup

    var body: some View {
        RingeeContentUnavailableView(
            "알람 없음",
            systemImage: group.systemImage,
            description: "오른쪽 위 + 버튼으로 \(group.title) 알람을 추가해 보세요."
        )
        .padding(.vertical, 8)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }
}

#Preview {
    AlarmListView()
        .environment(AlarmStore())
}
