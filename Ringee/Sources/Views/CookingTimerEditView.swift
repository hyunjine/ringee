import SwiftUI

/// 요리 타이머 추가 · 편집 시트.
/// 시간 · 분 · 초 휠과 빠른 추가 칩으로 시간을 정하고, 레이블 · 사운드를 고른다.
/// 편집 모드에서는 저장된 값으로 열리고 하단에서 삭제할 수 있다.
struct CookingTimerEditView: View {
    @Environment(CookingTimerStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var draft: CookingTimerDraft
    @State private var isConfirmingDelete = false
    @State private var isConfirmingDiscard = false

    init(route: CookingListView.EditorRoute) {
        switch route {
        case .add:
            _draft = State(initialValue: CookingTimerDraft())
        case .edit(let timer):
            _draft = State(initialValue: CookingTimerDraft(editing: timer))
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    DurationWheels(timer: $draft.timer)
                    QuickAddChips { draft.quickAdd($0) }
                    optionsCard
                    if !draft.isNew {
                        deleteButton
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 20)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(Color(.systemGroupedBackground))
            .navigationTitle(draft.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소", systemImage: "xmark", action: cancel)
                        .confirmationDialog(
                            "변경 사항을 폐기할까요?",
                            isPresented: $isConfirmingDiscard,
                            titleVisibility: .visible
                        ) {
                            Button("변경 사항 폐기", role: .destructive) { dismiss() }
                            Button("계속 편집", role: .cancel) {}
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장", systemImage: "checkmark", action: save)
                        .buttonStyle(.borderedProminent)
                        .disabled(!draft.canSave)
                }
            }
            // 변경 사항이 있으면 아래로 끌어 닫지 못하게 하고, X 로 닫을 때 폐기 여부를 묻는다.
            .interactiveDismissDisabled(draft.hasChanges)
        }
    }

    /// 레이블 · 사운드 카드
    private var optionsCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                Text("레이블")
                TextField("타이머", text: $draft.timer.label)
                    .multilineTextAlignment(.trailing)
                    .submitLabel(.done)
                    .foregroundStyle(.secondary)
            }
            .optionRow()

            Divider()
                .padding(.horizontal, 16)

            NavigationLink {
                SoundPickerView(selection: $draft.timer.sound)
            } label: {
                HStack(spacing: 8) {
                    Text("사운드")
                        .foregroundStyle(.primary)
                    Spacer(minLength: 16)
                    Text(draft.timer.sound.title)
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .optionRow()
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
        }
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 26))
    }

    /// 편집 모드에만 있는 "타이머 삭제" (빨강 Liquid Glass)
    private var deleteButton: some View {
        Button(role: .destructive) {
            isConfirmingDelete = true
        } label: {
            Text("타이머 삭제")
                .font(.body.weight(.medium))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .tint(.red)
        .confirmationDialog(
            "이 타이머를 삭제할까요?",
            isPresented: $isConfirmingDelete,
            titleVisibility: .visible
        ) {
            Button("삭제", role: .destructive, action: delete)
            Button("취소", role: .cancel) {}
        }
    }

    private func cancel() {
        if draft.hasChanges {
            isConfirmingDiscard = true
        } else {
            dismiss()
        }
    }

    private func save() {
        guard draft.canSave else { return }
        if draft.hasChanges {
            if draft.isNew {
                store.add(draft.result)
            } else {
                // 진행 중인 타이머에는 다음 시작부터 적용된다.
                store.update(draft.result)
            }
        }
        dismiss()
    }

    private func delete() {
        // 이 타이머로 시작한 진행 중 실행은 store.delete 가 함께 정지한다.
        store.delete(id: draft.original.id)
        dismiss()
    }
}

private extension View {
    /// 옵션 카드 한 줄: 52pt 높이, 좌우 16pt
    func optionRow() -> some View {
        font(.body)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
    }
}

/// 시간 · 분 · 초 휠 (0–23 · 0–59 · 0–59). 디자인의 Time Wheel 그대로:
/// 세 열이 카드 폭 전체의 회색 선택 바 하나를 함께 쓰고, 단위 이름은 선택된 값 바로 옆에 고정으로 둔다.
/// 값은 22pt, 위아래 행은 멀어질수록 흐려지며, 끝에서 처음으로 이어서 돈다.
private struct DurationWheels: View {
    nonisolated static let height: CGFloat = 216
    nonisolated static let rowHeight: CGFloat = 40

    @Binding var timer: CookingTimer

    var body: some View {
        HStack(spacing: 36) {
            WheelColumn(value: $timer.hours, count: 24, unit: "시간")
            WheelColumn(value: $timer.minutes, count: 60, unit: "분")
            WheelColumn(value: $timer.seconds, count: 60, unit: "초")
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .background {
            RoundedRectangle(cornerRadius: Self.rowHeight / 2)
                .fill(Color(.tertiarySystemFill))
                .frame(height: Self.rowHeight)
        }
    }
}

/// 휠 한 열. 숫자(36pt 폭, 오른쪽 정렬) + 6pt + 단위.
private struct WheelColumn: View {
    @Binding var value: Int
    /// 값 개수 (0 ..< count)
    let count: Int
    let unit: String

    /// 무한히 도는 것처럼 보이도록 값을 여러 번 반복한다.
    private static let loops = 200
    private static let valueWidth: CGFloat = 36
    private static let unitSpacing: CGFloat = 6

    @State private var row: Int?

    private var rowCount: Int { count * Self.loops }

    var body: some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(0..<rowCount, id: \.self) { index in
                    Text("\(index % count)")
                        .font(.system(size: 22))
                        .monospacedDigit()
                        .foregroundStyle(Color(.label))
                        .frame(width: Self.valueWidth, height: DurationWheels.rowHeight, alignment: .trailing)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .visualEffect { content, proxy in
                            content.opacity(Self.opacity(for: proxy.frame(in: .named(unit))))
                        }
                }
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .coordinateSpace(.named(unit))
        .contentMargins(.vertical, (DurationWheels.height - DurationWheels.rowHeight) / 2, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned(limitBehavior: .never))
        .scrollPosition(id: $row, anchor: .center)
        .overlay(alignment: .leading) {
            Text(unit)
                .font(.system(size: 17))
                .foregroundStyle(Color(.label))
                .offset(x: Self.valueWidth + Self.unitSpacing)
                .allowsHitTesting(false)
        }
        .frame(width: Self.valueWidth + Self.unitSpacing + unitWidth, height: DurationWheels.height)
        .onAppear { row = centeredRow(for: value) }
        .onChange(of: row) { _, newRow in
            guard let newRow, newRow % count != value else { return }
            value = newRow % count
        }
        .onChange(of: value) { _, newValue in
            // 칩으로 값이 바뀌면 가장 가까운 같은 값 행으로 돌린다.
            guard let row, row % count != newValue else { return }
            withAnimation { self.row = row - row % count + newValue }
        }
        .sensoryFeedback(.selection, trigger: value)
        .accessibilityElement()
        .accessibilityLabel(unit)
        .accessibilityValue("\(value)\(unit)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = (value + 1) % count
            case .decrement: value = (value + count - 1) % count
            @unknown default: break
            }
        }
    }

    /// "시간" 은 두 글자, "분" · "초" 는 한 글자 폭 (디자인: 31 · 16)
    private var unitWidth: CGFloat { unit.count > 1 ? 31 : 16 }

    /// 처음 열 때 반복 구간 가운데쯤의 같은 값 행
    private func centeredRow(for value: Int) -> Int {
        rowCount / 2 - (rowCount / 2) % count + value
    }

    /// 선택 줄에서 멀어질수록 흐리게: 0줄 1 · 1줄 0.47 · 2줄 0.21 (디자인 #3D3D42 55% · 25%)
    nonisolated private static func opacity(for frame: CGRect) -> Double {
        let center = DurationWheels.height / 2
        let distance = abs(frame.midY - center) / DurationWheels.rowHeight
        switch distance {
        case ..<1: return 1 - (1 - 0.47) * distance
        case ..<2: return 0.47 - (0.47 - 0.21) * (distance - 1)
        default: return max(0, 0.21 - 0.21 * (distance - 2))
        }
    }
}

/// 빠른 추가 칩 +10초 · +30초 · +1분 · +5분. 누를 때마다 현재 값에 더한다.
private struct QuickAddChips: View {
    let onAdd: (CookingTimerDraft.QuickAdd) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(CookingTimerDraft.QuickAdd.allCases) { chip in
                Button { onAdd(chip) } label: {
                    Text(chip.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 23)
                        .padding(.vertical, 8)
                        .background(Color.accentColor.opacity(0.12), in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(chip.title) 더하기")
            }
        }
    }
}

#Preview("새 타이머") {
    CookingTimerEditView(route: .add)
        .environment(CookingTimerStore.preview())
}

#Preview("편집") {
    CookingTimerEditView(route: .edit(CookingTimer.previewSamples[0]))
        .environment(CookingTimerStore.preview())
}
