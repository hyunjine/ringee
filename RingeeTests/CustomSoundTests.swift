import AVFoundation
import Foundation
import Testing
@testable import Ringee

struct AlarmSoundCodingTests {
    private struct Box: Codable, Equatable { var sound: AlarmSound }

    @Test func builtInSoundsKeepLegacyStrings() throws {
        let data = try JSONEncoder().encode(Box(sound: .bell))
        #expect(String(decoding: data, as: UTF8.self) == #"{"sound":"bell"}"#)
        #expect(try JSONDecoder().decode(Box.self, from: data).sound == .bell)
    }

    @Test func customSoundRoundTrips() throws {
        let id = UUID()
        let data = try JSONEncoder().encode(Box(sound: .custom(id)))
        #expect(String(decoding: data, as: UTF8.self).contains("custom:\(id.uuidString)"))
        #expect(try JSONDecoder().decode(Box.self, from: data).sound == .custom(id))
    }

    @Test func unknownValueFallsBackToDefault() throws {
        let data = Data(#"{"sound":"custom:not-a-uuid"}"#.utf8)
        #expect(try JSONDecoder().decode(Box.self, from: data).sound == .systemDefault)
        let other = Data(#"{"sound":"siren"}"#.utf8)
        #expect(try JSONDecoder().decode(Box.self, from: other).sound == .systemDefault)
    }

    @Test func customSoundUsesLibrarySoundsFile() {
        let id = UUID()
        let sound = AlarmSound.custom(id)
        #expect(sound.fileName == "ringee_custom_\(id.uuidString).caf")
        #expect(sound.fileURL?.deletingLastPathComponent().lastPathComponent == "Sounds")
        #expect(sound.fileURL?.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == "Library")
    }
}

struct CustomSoundNamingTests {
    @Test func keepsUniqueName() {
        #expect(CustomSound.uniqueName("아침 노래", existing: ["출근 브금"]) == "아침 노래")
    }

    @Test func appendsNumberForDuplicates() {
        #expect(CustomSound.uniqueName("아침 노래", existing: ["아침 노래"]) == "아침 노래 (2)")
        #expect(CustomSound.uniqueName("아침 노래", existing: ["아침 노래", "아침 노래 (2)"]) == "아침 노래 (3)")
    }

    @Test func trimsAndFillsEmptyName() {
        #expect(CustomSound.uniqueName("  기상  ", existing: []) == "기상")
        #expect(CustomSound.uniqueName("   ", existing: []) == "내 사운드")
    }

    @Test func timeText() {
        #expect(CustomSound.timeText(30) == "0:30")
        #expect(CustomSound.timeText(72.4) == "1:12")
        #expect(CustomSound.timeText(29.98) == "0:30")
        #expect(CustomSound.timeText(225) == "3:45")
    }
}

struct ClipRangeTests {
    @Test func keepsThirtySecondsInsideAudio() {
        #expect(CustomSoundClip.clampedRange(start: 42, total: 225) == ClipRange(start: 42, end: 72))
        #expect(CustomSoundClip.clampedRange(start: -5, total: 225) == ClipRange(start: 0, end: 30))
        #expect(CustomSoundClip.clampedRange(start: 220, total: 225) == ClipRange(start: 195, end: 225))
    }

    @Test func shortAudioUsesWholeClip() {
        #expect(CustomSoundClip.clampedRange(start: 10, total: 12) == ClipRange(start: 0, end: 12))
        #expect(CustomSoundClip.clampedRange(start: 3, total: 30) == ClipRange(start: 0, end: 30))
    }
}

struct SoundLinkTests {
    @Test func recognizesYouTubeLinks() {
        #expect(SoundLink("https://www.youtube.com/watch?v=abc123") == .youtube(URL(string: "https://www.youtube.com/watch?v=abc123")!))
        #expect(SoundLink("  https://youtu.be/abc123 ") == .youtube(URL(string: "https://youtu.be/abc123")!))
        #expect(SoundLink("youtu.be/abc123") == .youtube(URL(string: "https://youtu.be/abc123")!))
        #expect(SoundLink("https://music.youtube.com/watch?v=abc") != nil)
    }

    @Test func recognizesAudioFiles() {
        for ext in ["mp3", "m4a", "wav", "MP3"] {
            let url = "https://example.com/sounds/alarm.\(ext)?token=1"
            #expect(SoundLink(url) == .audioFile(URL(string: url)!))
        }
    }

    @Test func rejectsUnsupportedLinks() {
        #expect(SoundLink("") == nil)
        #expect(SoundLink("아침 노래") == nil)
        #expect(SoundLink("https://example.com/page.html") == nil)
        #expect(SoundLink("ftp://example.com/a.mp3") == nil)
        #expect(SoundLink("https://example.com/video.mp4") == nil)
    }

    @Test func mapsErrors() {
        #expect(SoundImportError.from(URLError(.notConnectedToInternet)) == .offline)
        #expect(SoundImportError.from(URLError(.badServerResponse)) == .unsupported)
        #expect(SoundImportError.from(AudioClipConverter.ConversionError.unreadable) == .unsupported)
        #expect(SoundImportError.offline.errorDescription == "인터넷 연결을 확인해 주세요.")
        #expect(SoundImportError.unsupported.errorDescription == "이 링크에서 소리를 가져올 수 없어요.")
    }

    @Test func invalidLinkFailsWithoutNetwork() async {
        await #expect(throws: SoundImportError.unsupported) {
            _ = try await SoundImporter().load("https://example.com/page.html")
        }
    }
}

/// 테스트용 오디오 파일. 앞 절반은 작게, 뒤 절반은 크게 울리는 사인파.
enum TestAudio {
    static func makeTone(seconds: Double, sampleRate: Double = 22_050, channels: AVAudioChannelCount = 1, fileExtension: String = "wav") throws -> URL {
        let directory = URL.temporaryDirectory.appending(path: "ringee-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "tone.\(fileExtension)")
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: channels)!
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let frames = AVAudioFrameCount(seconds * sampleRate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for channel in 0..<Int(channels) {
            let samples = buffer.floatChannelData![channel]
            for index in 0..<Int(frames) {
                let time = Double(index) / sampleRate
                let amplitude = time < seconds / 2 ? 0.1 : 0.9
                samples[index] = Float(amplitude * sin(2 * .pi * 440 * time))
            }
        }
        try file.write(from: buffer)
        file.close()
        return url
    }
}

struct AudioClipConverterTests {
    @Test func readsDuration() async throws {
        let url = try TestAudio.makeTone(seconds: 45)
        let duration = try await AudioClipConverter.duration(of: url)
        #expect(abs(duration - 45) < 0.05)
    }

    @Test func waveformFollowsLoudness() async throws {
        let url = try TestAudio.makeTone(seconds: 40)
        let peaks = try await AudioClipConverter.waveform(of: url, barCount: 56)
        #expect(peaks.count == 56)
        #expect(peaks.max() == 1)
        // 앞 절반(0.1)은 뒤 절반(0.9)의 약 1/9
        #expect(peaks[5] < 0.2)
        #expect(peaks[50] > 0.9)
    }

    @Test func exportsSelectedRangeAsLinearPCMCaf() async throws {
        let source = try TestAudio.makeTone(seconds: 60)
        let destination = source.deletingLastPathComponent().appending(path: "Sounds/clip.caf")
        try await AudioClipConverter.exportClip(from: source, range: ClipRange(start: 20, end: 50), to: destination)

        let file = try AVAudioFile(forReading: destination)
        let description = file.fileFormat.streamDescription.pointee
        #expect(description.mFormatID == kAudioFormatLinearPCM)
        #expect(description.mBitsPerChannel == 16)
        #expect(file.fileFormat.sampleRate == 44_100)
        #expect(file.fileFormat.channelCount == 2)
        let seconds = Double(file.length) / file.fileFormat.sampleRate
        #expect(abs(seconds - 30) < 0.1)
        #expect(destination.pathExtension == "caf")
        // 임시 파일이 남지 않는다
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: destination.deletingLastPathComponent().path())
        #expect(leftovers == ["clip.caf"])
    }

    @Test func exportsShortClipWhole() async throws {
        let source = try TestAudio.makeTone(seconds: 8, sampleRate: 48_000, channels: 2, fileExtension: "caf")
        let destination = source.deletingLastPathComponent().appending(path: "short.caf")
        let range = CustomSoundClip.clampedRange(start: 3, total: 8)
        try await AudioClipConverter.exportClip(from: source, range: range, to: destination)
        let file = try AVAudioFile(forReading: destination)
        #expect(abs(Double(file.length) / 44_100 - 8) < 0.1)
    }

    @Test func rejectsNonAudioFile() async throws {
        let directory = URL.temporaryDirectory.appending(path: "ringee-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "fake.mp3")
        try Data("<html>not audio</html>".utf8).write(to: url)
        await #expect(throws: AudioClipConverter.ConversionError.unreadable) {
            _ = try await AudioClipConverter.duration(of: url)
        }
    }
}

@MainActor
struct CustomSoundStoreTests {
    private func makeDefaults() -> UserDefaults {
        let suite = "ringee.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private func makeDirectory() -> URL {
        URL.temporaryDirectory.appending(path: "ringee-tests-\(UUID().uuidString)/Sounds")
    }

    @Test func addSavesFileAndMetadata() async throws {
        let defaults = makeDefaults()
        let directory = makeDirectory()
        let source = try TestAudio.makeTone(seconds: 50)
        let store = CustomSoundStore(defaults: defaults, directory: directory)

        let sound = try await store.add(name: "아침 노래", source: source, range: ClipRange(start: 10, end: 40))

        #expect(sound.name == "아침 노래")
        #expect(abs(sound.duration - 30) < 0.1)
        #expect(sound.durationText == "0:30")
        #expect(FileManager.default.fileExists(atPath: directory.appending(path: sound.fileName).path()))
        let reloaded = CustomSoundStore(defaults: defaults, directory: directory)
        #expect(reloaded.sounds == [sound])
        #expect(reloaded.title(for: sound.sound) == "아침 노래")
    }

    @Test func duplicateNameGetsSuffix() async throws {
        let store = CustomSoundStore(defaults: makeDefaults(), directory: makeDirectory())
        let source = try TestAudio.makeTone(seconds: 5)
        let range = CustomSoundClip.clampedRange(start: 0, total: 5)
        let first = try await store.add(name: "기상", source: source, range: range)
        let second = try await store.add(name: "기상", source: source, range: range)
        #expect(first.name == "기상")
        #expect(second.name == "기상 (2)")
        #expect(first.fileName != second.fileName)
    }

    @Test func deleteRemovesFileAndMetadata() async throws {
        let defaults = makeDefaults()
        let directory = makeDirectory()
        let store = CustomSoundStore(defaults: defaults, directory: directory)
        let source = try TestAudio.makeTone(seconds: 5)
        let sound = try await store.add(name: "삭제", source: source, range: ClipRange(start: 0, end: 5))

        store.delete(sound)

        #expect(store.sounds.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: directory.appending(path: sound.fileName).path()))
        #expect(CustomSoundStore(defaults: defaults, directory: directory).sounds.isEmpty)
        #expect(store.title(for: sound.sound) == "기본")
    }

    @Test func failedConversionAddsNothing() async throws {
        let store = CustomSoundStore(defaults: makeDefaults(), directory: makeDirectory())
        let bogus = URL.temporaryDirectory.appending(path: "missing-\(UUID().uuidString).mp3")
        await #expect(throws: (any Error).self) {
            try await store.add(name: "x", source: bogus, range: ClipRange(start: 0, end: 30))
        }
        #expect(store.sounds.isEmpty)
    }

    @Test func cookingTimersFallBackToDefaultWhenSoundDeleted() {
        let suite = "ringee.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let custom = AlarmSound.custom(UUID())
        let store = CookingTimerStore(defaults: defaults)
        store.add(CookingTimer(label: "라면", minutes: 4, sound: custom))
        store.add(CookingTimer(label: "달걀", minutes: 7, sound: .bell))

        store.replaceSound(custom, with: .systemDefault)

        #expect(store.timers.map(\.sound) == [.systemDefault, .bell])
        #expect(CookingTimerStore(defaults: defaults).timers.map(\.sound) == [.systemDefault, .bell])
    }
}

@MainActor
struct AlarmStoreCustomSoundTests {
    @Test func alarmsFallBackToDefaultWhenSoundDeleted() async throws {
        let suite = "RingeeTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let custom = AlarmSound.custom(UUID())
        let withCustom = AlarmItem(hour: 7, minute: 0, label: "기상", sound: custom, isEnabled: false)
        let withBell = AlarmItem(hour: 8, minute: 0, label: "출근", sound: .bell, isEnabled: false)
        defaults.set(try JSONEncoder().encode([withCustom, withBell]), forKey: "ringee.alarmItems")
        let store = AlarmStore(defaults: defaults)

        await store.replaceSound(custom, with: .systemDefault)

        let byID = Dictionary(uniqueKeysWithValues: store.items.map { ($0.id, $0) })
        #expect(byID[withCustom.id]?.sound == .systemDefault)
        #expect(byID[withBell.id]?.sound == .bell)
        let reloaded = Dictionary(uniqueKeysWithValues: AlarmStore(defaults: defaults).items.map { ($0.id, $0) })
        #expect(reloaded[withCustom.id]?.sound == .systemDefault)
    }
}
