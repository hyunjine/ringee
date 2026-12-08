import SwiftUI

/// 알람 사운드를 고르는 화면 (디자인 05). 항목을 누르면 선택과 함께 미리듣기를 재생한다.
/// 알람 시트와 요리 타이머 시트가 함께 쓴다. "내 사운드" 는 링크로 추가한 사운드다 (#52).
struct SoundPickerView: View {
    @Binding var selection: AlarmSound
    @Environment(CustomSoundStore.self) private var customSounds
    @Environment(AlarmStore.self) private var alarmStore
    @Environment(CookingTimerStore.self) private var cookingStore
    @State private var player = SoundPreviewPlayer()
    @State private var isAddingFromLink = Self.opensLinkImportForDesignCheck

    var body: some View {
        List {
            Section("알람 사운드") {
                ForEach(AlarmSound.builtIn) { sound in
                    row(title: sound.title, sound: sound)
                }
            }

            Section("내 사운드") {
                ForEach(customSounds.sounds) { custom in
                    row(title: custom.name, sound: custom.sound, length: custom.durationText)
                }
                .onDelete(perform: delete)

                Button("링크로 사운드 추가") {
                    player.stop()
                    isAddingFromLink = true
                }
                .foregroundStyle(.tint)
            }
        }
        .navigationTitle("사운드")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $isAddingFromLink) {
            SoundLinkImportView { saved in
                selection = saved.sound
                isAddingFromLink = false
            }
        }
        .onChange(of: isAddingFromLink) { _, isAdding in
            // 링크 추가 흐름을 벗어나면 내려받아 둔 임시 파일을 지운다.
            if !isAdding { try? FileManager.default.removeItem(at: SoundImporter.workingDirectory) }
        }
        .onDisappear { player.stop() }
    }

    private func row(title: String, sound: AlarmSound, length: String? = nil) -> some View {
        Button {
            selection = sound
            player.play(sound)
        } label: {
            HStack {
                Text(title)
                    .foregroundStyle(Color(.label)) // 버튼 안의 .primary 는 틴트색이 되므로 고정 색을 쓴다
                Spacer()
                if player.playingSound == sound {
                    Image(systemName: "speaker.wave.2.fill")
                        .foregroundStyle(Color(.secondaryLabel))
                        .symbolEffect(.variableColor.iterative)
                }
                if let length {
                    Text(length)
                        .foregroundStyle(Color(.secondaryLabel))
                        .monospacedDigit()
                }
                if selection == sound {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                        .fontWeight(.semibold)
                }
            }
            .contentShape(.rect)
        }
        .accessibilityAddTraits(selection == sound ? .isSelected : [])
    }

    /// 내 사운드를 지운다. 이 사운드를 쓰던 알람 · 요리 타이머(와 지금 편집 중인 값)는 기본 사운드로 바꾼다.
    private func delete(at offsets: IndexSet) {
        let removed = offsets.map { customSounds.sounds[$0] }
        for custom in removed {
            if player.playingSound == custom.sound { player.stop() }
            customSounds.delete(custom)
            if selection == custom.sound { selection = .systemDefault }
            cookingStore.replaceSound(custom.sound, with: .systemDefault)
            Task { await alarmStore.replaceSound(custom.sound, with: .systemDefault) }
        }
    }

    #if DEBUG
    /// `-soundDesignCheck link|live` 로 실행하면 "링크로 추가" 화면을 바로 연다.
    private static var opensLinkImportForDesignCheck: Bool {
        ["link", "live"].contains(UserDefaults.standard.string(forKey: "soundDesignCheck"))
    }
    #else
    private static let opensLinkImportForDesignCheck = false
    #endif
}

#Preview {
    NavigationStack {
        SoundPickerView(selection: .constant(.bell))
    }
    .environment(CustomSoundStore())
    .environment(AlarmStore())
    .environment(CookingTimerStore())
}
