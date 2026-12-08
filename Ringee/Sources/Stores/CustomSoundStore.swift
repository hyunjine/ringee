import Foundation
import Observation

/// 링크로 추가한 내 사운드 목록 (#52).
/// 소리 파일은 `Library/Sounds` 에 LPCM caf 로, 목록(이름 · 파일 이름 · 길이)은 UserDefaults 에 JSON 으로 저장한다.
@Observable
final class CustomSoundStore {
    /// 추가한 순서
    private(set) var sounds: [CustomSound] = []

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let storageKey = "ringee.customSounds"

    init(defaults: UserDefaults = .standard, directory: URL = CustomSound.soundsDirectory) {
        self.defaults = defaults
        self.directory = directory
        load()
    }

    func sound(id: UUID) -> CustomSound? {
        sounds.first { $0.id == id }
    }

    /// 화면에 보여 줄 사운드 이름. 지워진 내 사운드는 "기본" 으로 보여 준다.
    func title(for sound: AlarmSound) -> String {
        guard case .custom(let id) = sound else { return sound.title }
        return self.sound(id: id)?.name ?? AlarmSound.systemDefault.title
    }

    /// 같은 이름이 있으면 " (2)" 를 붙인 이름
    func uniqueName(for proposed: String) -> String {
        CustomSound.uniqueName(proposed, existing: sounds.map(\.name))
    }

    /// `source` 의 `range` 구간을 caf 로 저장하고 목록에 추가한다.
    @discardableResult
    func add(name: String, source: URL, range: ClipRange) async throws -> CustomSound {
        let id = UUID()
        let written = try await AudioClipConverter.exportClip(
            from: source, range: range, to: directory.appending(path: CustomSound.fileName(for: id))
        )
        // 변환하는 동안 같은 이름이 추가됐을 수도 있으니 저장 직전에 이름을 정한다.
        let sound = CustomSound(id: id, name: uniqueName(for: name), duration: written)
        sounds.append(sound)
        persist()
        return sound
    }

    /// 목록과 파일에서 지운다. 이 사운드를 쓰던 알람 · 타이머는 호출하는 쪽에서 기본 사운드로 바꾼다.
    func delete(_ sound: CustomSound) {
        sounds.removeAll { $0.id == sound.id }
        persist()
        try? FileManager.default.removeItem(at: directory.appending(path: sound.fileName))
    }

    func fileURL(for sound: CustomSound) -> URL {
        directory.appending(path: sound.fileName)
    }

    #if DEBUG
    /// 디자인 확인용 샘플 (파일 없이 목록만, 저장하지 않음)
    func seedForDesignCheck(_ sounds: [CustomSound]) {
        self.sounds = sounds
    }
    #endif

    // MARK: - Private

    private func load() {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([CustomSound].self, from: data)
        else { return }
        sounds = decoded
    }

    private func persist() {
        let data = try? JSONEncoder().encode(sounds)
        defaults.set(data, forKey: storageKey)
    }
}
