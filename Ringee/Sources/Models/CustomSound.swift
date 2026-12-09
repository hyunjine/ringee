import Foundation

/// 링크로 추가한 내 사운드 (#52). 소리 파일은 `Library/Sounds/<fileName>` (LPCM caf) 에 있다.
nonisolated struct CustomSound: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var name: String
    let fileName: String
    /// 저장한 구간 길이 (초)
    let duration: TimeInterval

    init(id: UUID = UUID(), name: String, duration: TimeInterval) {
        self.id = id
        self.name = name
        self.fileName = Self.fileName(for: id)
        self.duration = duration
    }

    var sound: AlarmSound { .custom(id) }

    /// "0:30" 처럼 보여 줄 길이
    var durationText: String { Self.timeText(duration) }

    static func fileName(for id: UUID) -> String {
        "ringee_custom_\(id.uuidString).caf"
    }

    /// AlarmKit (`AlertSound.named`) 이 찾는 앱 컨테이너의 `Library/Sounds`
    static var soundsDirectory: URL {
        URL.libraryDirectory.appending(path: "Sounds", directoryHint: .isDirectory)
    }

    /// 초를 "m:ss" 로 (가장 가까운 초로 반올림)
    static func timeText(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return "\(total / 60):" + String(format: "%02d", total % 60)
    }

    /// 이미 있는 이름과 겹치면 " (2)", " (3)" … 을 붙인다. 비어 있으면 "내 사운드".
    static func uniqueName(_ proposed: String, existing: some Sequence<String>) -> String {
        let trimmed = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? "내 사운드" : trimmed
        let taken = Set(existing)
        guard taken.contains(base) else { return base }
        var index = 2
        while taken.contains("\(base) (\(index))") { index += 1 }
        return "\(base) (\(index))"
    }
}

/// 알람으로 쓸 구간 (초). 길이는 최대 `CustomSoundClip.maxLength`.
nonisolated struct ClipRange: Equatable, Sendable {
    var start: TimeInterval
    var end: TimeInterval
    var duration: TimeInterval { end - start }
}

nonisolated enum CustomSoundClip {
    /// 알람으로 저장하는 구간 길이
    static let maxLength: TimeInterval = 30

    /// `start` 에서 시작하는 구간을 전체 길이 안으로 맞춘다.
    /// 전체가 `length` 이하이면 전체를 쓴다.
    static func clampedRange(start: TimeInterval, total: TimeInterval, length: TimeInterval = maxLength) -> ClipRange {
        let total = max(0, total)
        guard total > length else { return ClipRange(start: 0, end: total) }
        let start = min(max(0, start), total - length)
        return ClipRange(start: start, end: start + length)
    }
}
