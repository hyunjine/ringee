#if DEBUG
import AVFoundation
import SwiftUI

/// 디자인 확인용 (#52). `-soundDesignCheck picker|link|range|live` 로 실행하면 사운드 화면을 바로 연다.
/// - picker: 샘플 내 사운드 2개가 있는 05 사운드 선택 (저장하지 않음)
/// - link: 05 에서 S-A 링크로 추가를 연 상태 (`-soundDesignCheckLink <주소>` 로 링크를 채울 수 있다)
/// - range: 합성한 3:45 소리로 S-B 구간 선택 (0:42 부터)
/// - live: 실제 저장소 그대로 05 (링크 가져오기 끝까지 확인할 때)
struct SoundDesignCheckView: View {
    let mode: String

    @Environment(CustomSoundStore.self) private var customSounds
    @State private var selection: AlarmSound = .chime
    @State private var sampleAudio: LoadedAudio?

    var body: some View {
        NavigationStack {
            Group {
                if mode == "range" {
                    if let sampleAudio {
                        SoundClipEditorView(audio: sampleAudio, initialStart: 42) { _ in }
                    } else {
                        ProgressView()
                    }
                } else {
                    SoundPickerView(selection: $selection)
                }
            }
        }
        .task {
            switch mode {
            case "picker", "link":
                customSounds.seedForDesignCheck([
                    CustomSound(name: "아침 노래", duration: 30),
                    CustomSound(name: "출근 브금", duration: 30),
                ])
            case "range":
                sampleAudio = try? Self.makeSampleAudio()
            default:
                break
            }
        }
    }

    /// 크기가 오르내리는 3분 45초짜리 톤을 임시 폴더에 만든다.
    private static func makeSampleAudio() throws -> LoadedAudio {
        let url = URL.temporaryDirectory.appending(path: "ringee-design-check.caf")
        try? FileManager.default.removeItem(at: url)
        let sampleRate = 8_000.0
        let duration = 225.0
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let frames = AVAudioFrameCount(sampleRate * duration)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        let samples = buffer.floatChannelData![0]
        for index in 0..<Int(frames) {
            let time = Double(index) / sampleRate
            let envelope = 0.25 + 0.75 * abs(sin(time * 0.9) * sin(time * 0.23 + 1))
            samples[index] = Float(envelope * sin(2 * .pi * 440 * time))
        }
        try file.write(from: buffer)
        file.close()
        return LoadedAudio(fileURL: url, title: "아침 노래", duration: duration)
    }
}
#endif
