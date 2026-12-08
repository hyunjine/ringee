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
            Form {
                Section {
                    DurationWheels(timer: $draft.timer)
                    QuickAddChips { draft.quickAdd($0) }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 8, trailing: 0))

                Section {
                    LabeledContent("레이블") {
                        TextField("타이머", text: $draft.timer.label)
                            .multilineTextAlignment(.trailing)
                            .submitLabel(.done)
                    }
                    NavigationLink {
                        SoundPickerView(selection: $draft.timer.sound)
                    } label: {
                        LabeledContent("사운드", value: draft.timer.sound.title)
                    }
                }

                if !draft.isNew {
                    Section {
                        Button("타이머 삭제", role: .destructive) {
                            isConfirmingDelete = true
                        }
                        .frame(maxWidth: .infinity)
                        .confirmationDialog(
                            "이 타이머를 삭제할까요?",
                            isPresented: $isConfirmingDelete,
                            titleVisibility: .visible
                        ) {
                            Button("삭제", role: .destructive, action: delete)
                            Button("취소", role: .cancel) {}
                        }
                    }
                }
            }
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
        // TODO(#25): 이 타이머로 시작한 진행 중 타이머가 있으면 함께 정지한다.
        store.delete(id: draft.original.id)
        dismiss()
    }
}

/// 시간 · 분 · 초 휠 (0–23 · 0–59 · 0–59). 단위 이름은 휠 옆에 고정으로 둔다.
private struct DurationWheels: View {
    @Binding var timer: CookingTimer

    var body: some View {
        HStack(spacing: 0) {
            wheel(selection: $timer.hours, range: 0...23, unit: "시간")
            wheel(selection: $timer.minutes, range: 0...59, unit: "분")
            wheel(selection: $timer.seconds, range: 0...59, unit: "초")
        }
        .frame(height: 216)
    }

    private func wheel(selection: Binding<Int>, range: ClosedRange<Int>, unit: String) -> some View {
        HStack(spacing: 4) {
            Picker(unit, selection: selection) {
                ForEach(range, id: \.self) { value in
                    Text("\(value)")
                        .monospacedDigit()
                        .tag(value)
                }
            }
            .pickerStyle(.wheel)
            .labelsHidden()
            .frame(minWidth: 0, maxWidth: .infinity)
            .clipped()

            Text(unit)
                .font(.body.weight(.semibold))
                .frame(width: 36, alignment: .leading)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
    }
}

/// 빠른 추가 칩 +10초 · +30초 · +1분 · +5분. 누를 때마다 현재 값에 더한다.
private struct QuickAddChips: View {
    let onAdd: (CookingTimerDraft.QuickAdd) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(CookingTimerDraft.QuickAdd.allCases) { chip in
                Button(chip.title) { onAdd(chip) }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(.accentColor)
                    .monospacedDigit()
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("\(chip.title) 더하기")
            }
        }
        .frame(maxWidth: .infinity)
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
