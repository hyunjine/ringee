import ActivityKit
import Foundation

/// 알람이 울릴 때 재생되는 사운드.
/// 내장 사운드는 앱 번들의 caf 파일을, 내 사운드(`custom`)는 `Library/Sounds` 의 caf 파일을 쓴다.
/// `fileName` 이 nil 이면 시스템 기본 알람 사운드를 사용한다.
/// 저장할 때는 문자열 하나로 인코딩한다 (내장: "bell", 내 사운드: "custom:<UUID>").
nonisolated enum AlarmSound: Hashable, Codable, Identifiable, Sendable {
    case systemDefault
    case bell
    case beep
    case chime
    case morning
    /// 링크로 추가한 내 사운드 (#52). 값은 `CustomSound.id`.
    case custom(UUID)

    /// 사운드 선택 화면 "알람 사운드" 섹션의 내장 사운드
    static let builtIn: [AlarmSound] = [.systemDefault, .bell, .beep, .chime, .morning]

    private static let customPrefix = "custom:"

    var id: String { storageValue }

    /// 저장용 문자열
    var storageValue: String {
        switch self {
        case .systemDefault: "systemDefault"
        case .bell: "bell"
        case .beep: "beep"
        case .chime: "chime"
        case .morning: "morning"
        case .custom(let id): Self.customPrefix + id.uuidString
        }
    }

    init?(storageValue: String) {
        if storageValue.hasPrefix(Self.customPrefix) {
            guard let id = UUID(uuidString: String(storageValue.dropFirst(Self.customPrefix.count))) else { return nil }
            self = .custom(id)
            return
        }
        guard let sound = Self.builtIn.first(where: { $0.storageValue == storageValue }) else { return nil }
        self = sound
    }

    /// 알 수 없는 값은 기본 사운드로 읽는다.
    init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = AlarmSound(storageValue: value) ?? .systemDefault
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(storageValue)
    }

    var isCustom: Bool {
        if case .custom = self { true } else { false }
    }

    /// 내장 사운드 이름. 내 사운드 이름은 `CustomSoundStore.title(for:)` 로 얻는다.
    var title: String {
        switch self {
        case .systemDefault: "기본"
        case .bell: "클래식 벨"
        case .beep: "디지털 비프"
        case .chime: "부드러운 차임"
        case .morning: "아침 멜로디"
        case .custom: "내 사운드"
        }
    }

    /// 사운드 파일 이름 (확장자 포함). 내장은 앱 번들, 내 사운드는 `Library/Sounds` 에 있다.
    var fileName: String? {
        switch self {
        case .systemDefault: nil
        case .bell: "ringee_bell.caf"
        case .beep: "ringee_beep.caf"
        case .chime: "ringee_chime.caf"
        case .morning: "ringee_morning.caf"
        case .custom(let id): CustomSound.fileName(for: id)
        }
    }

    var fileURL: URL? {
        guard let fileName else { return nil }
        if case .custom = self {
            return CustomSound.soundsDirectory.appending(path: fileName)
        }
        return Bundle.main.url(forResource: fileName, withExtension: nil)
    }

    /// 실제로 울릴 수 있는 사운드. 내 사운드인데 파일이 없으면 기본 사운드다.
    var playable: AlarmSound {
        guard isCustom, let fileURL else { return self }
        return FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)) ? self : .systemDefault
    }

    /// AlarmKit 이 쓰는 사운드. `.named` 는 앱 번들과 `Library/Sounds` 에서 파일을 찾는다.
    var alertSound: AlertConfiguration.AlertSound {
        guard let fileName else { return .default }
        return .named(fileName)
    }
}
