import SwiftUI

/// 빠른 알람 사운드를 고르는 시트 (#73). 05 사운드 선택을 바로 띄우고, X 는 고른 값을 버리고 ✓ 는 저장한다.
/// X · ✓ 는 사운드 목록에만 있고, 링크로 추가 · 구간 선택으로 들어가면 뒤로 버튼이 대신한다.
struct QuickAlarmSoundView: View {
    @Environment(AlarmStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var selection: AlarmSound

    /// `sound` 는 시트를 여는 시점의 설정(`AlarmStore.quickAlarmSound`)이다.
    init(sound: AlarmSound) {
        _selection = State(initialValue: sound)
    }

    var body: some View {
        NavigationStack {
            SoundPickerView(selection: $selection)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .cancel) { dismiss() }
                            .accessibilityLabel("취소")
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(role: .confirm) {
                            store.setQuickAlarmSound(selection)
                            dismiss()
                        }
                        .accessibilityLabel("저장")
                    }
                }
        }
        .presentationDragIndicator(.visible)
    }
}

#Preview {
    QuickAlarmSoundView(sound: .bell)
        .environment(AlarmStore())
        .environment(CustomSoundStore())
        .environment(CookingTimerStore())
}
