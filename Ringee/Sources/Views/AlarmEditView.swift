import SwiftUI

/// 알람 추가 · 편집 시트. 위쪽 세그먼트로 그룹(사무실 · 재택 · 일반)을 고르면 요일 영역만 그 그룹 규칙으로 바뀐다.
/// - 사무실 · 재택: 월–금 요일 칩. 하위 그룹이 공유하는 요일이라, 저장하면 같은 그룹 알람 전체에 반영된다.
/// - 일반: "반복" 요약 + 일–토 요일 칩. 모두 해제하면 "반복 안 함" (다음에 오는 그 시각에 한 번).
/// `editing` 이 있으면 그 알람을 편집하고(그룹을 바꾸면 그 그룹으로 옮긴다), 없으면 `group` 으로 새 알람을 추가한다.
struct AlarmEditView: View {
    @Environment(AlarmStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    private let editing: AlarmItem?

    @State private var draft: AlarmDraft
    @State private var isSaving = false
    @State private var isConfirmingDelete = false
    @State private var errorMessage: String?
    /// 알람은 저장됐지만 출근 요일 반영에 실패한 경우. 오류를 보여 준 뒤 시트를 닫는다.
    @State private var dismissesAfterError = false

    /// `commuteSchedule` 은 시트를 여는 시점의 저장소 출근 요일(`AlarmStore.commuteSchedule`)이다.
    init(editing: AlarmItem? = nil, group: AlarmGroup = .general, commuteSchedule: CommuteSchedule?) {
        self.editing = editing
        _draft = State(initialValue: AlarmDraft(editing: editing, group: group, commuteSchedule: commuteSchedule))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("그룹", selection: $draft.group) {
                        ForEach(AlarmGroup.allCases) { group in
                            Text(group.title).tag(group)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .accessibilityLabel("그룹")
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())

                Section {
                    DatePicker("시간", selection: time, displayedComponents: .hourAndMinute)
                        .datePickerStyle(.wheel)
                        .labelsHidden()
                        .frame(maxWidth: .infinity)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())

                weekdaySection

                Section {
                    LabeledContent("레이블") {
                        TextField("알람", text: $draft.label)
                            .multilineTextAlignment(.trailing)
                    }
                    NavigationLink {
                        SoundPickerView(selection: $draft.sound)
                    } label: {
                        LabeledContent("사운드", value: draft.sound.title)
                    }
                    Toggle("다시 알림", isOn: $draft.snoozeEnabled)
                    Picker("다시 알림 연기 시간", selection: $draft.snoozeMinutes) {
                        ForEach(draft.snoozeOptions, id: \.self) { minutes in
                            Text("\(minutes)분").tag(minutes)
                        }
                    }
                    .pickerStyle(.menu)
                    .disabled(!draft.snoozeEnabled)
                }

                if editing != nil {
                    Section {
                        Button(role: .destructive) {
                            isConfirmingDelete = true
                        } label: {
                            Text("알람 삭제")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glassProminent)
                        .tint(.red)
                        .controlSize(.large)
                        .disabled(isSaving)
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
            }
            .listSectionSpacing(.compact)
            .navigationTitle(draft.group.title)
            .navigationBarTitleDisplayMode(.inline)
            .animation(.default, value: draft.group)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .cancel) { dismiss() }
                        .accessibilityLabel("취소")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) {
                        Task { await save() }
                    }
                    .accessibilityLabel("저장")
                    .disabled(isSaving)
                }
            }
            .confirmationDialog("이 알람을 삭제할까요?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
                Button("알람 삭제", role: .destructive) { delete() }
                Button("취소", role: .cancel) {}
            }
            .alert(
                "알람을 저장하지 못했습니다",
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button("확인", role: .cancel) {
                    if dismissesAfterError { dismiss() }
                }
            } message: {
                Text(errorMessage ?? "")
            }
            .interactiveDismissDisabled(isSaving)
        }
    }

    /// 그룹별 요일 카드. 사무실 · 재택은 월–금 칩 + 울리지 않는 그룹 안내, 일반은 "반복" 행 + 일–토 칩.
    @ViewBuilder
    private var weekdaySection: some View {
        Section {
            if !draft.group.isCommute {
                LabeledContent("반복", value: draft.repeatSummary)
            }
            WeekdayChips(days: draft.chipDays, selection: draft.selectedWeekdays) { day in
                draft.toggle(day)
            }
        } footer: {
            if let notice = draft.silencedNotice {
                Text(notice)
            }
        }
    }

    private var time: Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(bySettingHour: draft.hour, minute: draft.minute, second: 0, of: .now) ?? .now
            },
            set: { date in
                let components = Calendar.current.dateComponents([.hour, .minute], from: date)
                draft.hour = components.hour ?? 0
                draft.minute = components.minute ?? 0
            }
        )
    }

    /// 알람을 먼저 저장한 뒤 출근 요일을 반영한다.
    /// 출근 요일을 바꾸면 저장소가 출근 알람을 새 ID 로 다시 등록하므로, 알람 저장은 그 전에 저장소의 최신 값으로 한다.
    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do {
            if let editing {
                let current = store.items.first { $0.id == editing.id } ?? editing
                try await store.update(current, with: draft.item)
            } else {
                try await store.add(draft.item)
            }
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        if let change = draft.commuteWeekdaysChange {
            do {
                try await store.setCommuteWeekdays(change.days, for: change.group)
            } catch {
                dismissesAfterError = true
                errorMessage = error.localizedDescription
                return
            }
        }
        dismiss()
    }

    private func delete() {
        guard let editing else { return }
        let current = store.items.first { $0.id == editing.id } ?? editing
        store.delete(current)
        dismiss()
    }
}

/// 원형 요일 칩. 여러 요일을 선택할 수 있고, 누르면 `onToggle` 로 알린다.
private struct WeekdayChips: View {
    let days: [AlarmWeekday]
    let selection: Set<AlarmWeekday>
    let onToggle: (AlarmWeekday) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(days) { day in
                let isSelected = selection.contains(day)
                Button {
                    onToggle(day)
                } label: {
                    Text(day.shortName)
                        .font(.headline)
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(isSelected ? Color.accentColor : Color(.tertiarySystemFill)))
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .accessibilityLabel("\(day.shortName)요일")
                .accessibilityValue(isSelected ? "선택됨" : "선택 안 됨")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}

#Preview {
    AlarmEditView(group: .office, commuteSchedule: CommuteSchedule(office: [.monday, .tuesday, .wednesday]))
        .environment(AlarmStore())
}
