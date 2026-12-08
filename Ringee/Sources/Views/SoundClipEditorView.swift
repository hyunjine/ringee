import AVFoundation
import Observation
import SwiftUI

/// 구간 선택 (디자인 S-B). 불러온 소리에서 알람으로 쓸 30초 구간과 이름을 정해 저장한다.
struct SoundClipEditorView: View {
    let audio: LoadedAudio
    let onSaved: (CustomSound) -> Void

    @Environment(CustomSoundStore.self) private var customSounds
    @State private var name: String
    @State private var start: TimeInterval = 0
    @State private var peaks: [Float] = []
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var preview = ClipPreviewPlayer()

    init(audio: LoadedAudio, initialStart: TimeInterval = 0, onSaved: @escaping (CustomSound) -> Void) {
        self.audio = audio
        self.onSaved = onSaved
        _name = State(initialValue: audio.title)
        var initialStart = initialStart
        #if DEBUG
        // `-soundDesignCheckStart <초>` 로 실행하면 그 위치에서 구간을 시작한다 (끝까지 확인용).
        if initialStart == 0 { initialStart = UserDefaults.standard.double(forKey: "soundDesignCheckStart") }
        #endif
        _start = State(initialValue: CustomSoundClip.clampedRange(start: initialStart, total: audio.duration).start)
    }

    private var range: ClipRange {
        CustomSoundClip.clampedRange(start: start, total: audio.duration)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SoundFormSectionHeader("이름")
                TextField("내 사운드", text: $name)
                    .submitLabel(.done)
                    .soundFormCard()

                SoundFormSectionHeader("구간 · \(Int(range.duration.rounded()))초")
                    .padding(.top, 24)
                rangeCard

                VStack(alignment: .leading, spacing: 6) {
                    if let errorMessage {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                    }
                    Text("파형을 끌어 30초 구간을 옮기세요. 알람이 울리면 이 구간을 반복해요.")
                        .foregroundStyle(.secondary)
                }
                .font(.footnote)
                .padding(.horizontal, 20)
                .padding(.top, 7)

                Button(action: save) {
                    ZStack {
                        Text("저장")
                            .opacity(isSaving ? 0 : 1)
                        if isSaving {
                            ProgressView()
                                .tint(.white)
                        }
                    }
                    .font(.body.weight(.medium))
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .allowsHitTesting(!isSaving)
                .padding(.top, 24)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color(.systemGroupedBackground))
        .navigationTitle("구간 선택")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            peaks = (try? await AudioClipConverter.waveform(of: audio.fileURL)) ?? []
            #if DEBUG
            // `-soundDesignCheckAutoSave <초>` 로 실행하면 파형을 그린 뒤 그만큼 기다렸다가 저장한다 (끝까지 확인용).
            let delay = UserDefaults.standard.double(forKey: "soundDesignCheckAutoSave")
            if delay > 0 {
                try? await Task.sleep(for: .seconds(delay))
                save()
            }
            #endif
        }
        .onChange(of: start) { preview.stop() }
        .onDisappear { preview.stop() }
    }

    private var rangeCard: some View {
        VStack(spacing: 12) {
            ClipWaveformSelector(
                peaks: peaks,
                total: audio.duration,
                range: range,
                start: $start
            )
            .frame(height: 72)

            ZStack {
                HStack {
                    Text("0:00")
                    Spacer()
                    Text(CustomSound.timeText(audio.duration))
                }
                .font(.footnote)
                .foregroundStyle(.secondary)

                Text("\(CustomSound.timeText(range.start)) – \(CustomSound.timeText(range.end))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.tint)
            }
            .monospacedDigit()

            Button {
                if preview.isPlaying {
                    preview.stop()
                } else {
                    preview.play(audio.fileURL, range: range)
                }
            } label: {
                Label("미리 듣기", systemImage: preview.isPlaying ? "stop.fill" : "play.fill")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(Color.accentColor.opacity(0.12), in: .capsule)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
            .accessibilityLabel(preview.isPlaying ? "미리 듣기 정지" : "미리 듣기")
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 26))
    }

    private func save() {
        guard !isSaving else { return }
        preview.stop()
        isSaving = true
        errorMessage = nil
        let range = range
        Task {
            defer { isSaving = false }
            do {
                let sound = try await customSounds.add(name: name, source: audio.fileURL, range: range)
                try? FileManager.default.removeItem(at: audio.fileURL)
                onSaved(sound)
            } catch {
                errorMessage = "사운드를 저장하지 못했어요."
            }
        }
    }
}

/// 파형 막대 위에 30초 선택 창을 겹쳐 그리고, 가로로 끌어 구간을 옮긴다.
/// 전체가 30초 이하이면 창이 전체를 덮고 움직이지 않는다.
private struct ClipWaveformSelector: View {
    let peaks: [Float]
    let total: TimeInterval
    let range: ClipRange
    @Binding var start: TimeInterval

    @State private var dragOrigin: TimeInterval?

    private var isMovable: Bool { total > CustomSoundClip.maxLength }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let windowX = total > 0 ? width * range.start / total : 0
            let windowWidth = total > 0 ? width * range.duration / total : width

            ZStack(alignment: .leading) {
                bars(width: width, height: height, windowX: windowX, windowWidth: windowWidth)

                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.accentColor.opacity(0.12))
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .frame(width: max(windowWidth, 12), height: height)
                    .offset(x: windowX)
            }
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard isMovable, width > 0 else { return }
                        let origin = dragOrigin ?? range.start
                        if dragOrigin == nil { dragOrigin = origin }
                        let delta = value.translation.width / width * total
                        start = CustomSoundClip.clampedRange(start: origin + delta, total: total).start
                    }
                    .onEnded { _ in dragOrigin = nil }
            )
        }
        .accessibilityElement()
        .accessibilityLabel("구간")
        .accessibilityValue("시작 \(Self.spoken(range.start)), 끝 \(Self.spoken(range.end))")
        .accessibilityHint(isMovable ? "위아래로 쓸어 1초씩 옮기세요." : "")
        .accessibilityAdjustableAction { direction in
            guard isMovable else { return }
            switch direction {
            case .increment: start = CustomSoundClip.clampedRange(start: range.start.rounded(.down) + 1, total: total).start
            case .decrement: start = CustomSoundClip.clampedRange(start: range.start.rounded(.up) - 1, total: total).start
            @unknown default: break
            }
        }
    }

    private func bars(width: CGFloat, height: CGFloat, windowX: CGFloat, windowWidth: CGFloat) -> some View {
        let count = max(peaks.count, 1)
        let slot = width / CGFloat(count)
        let barWidth = min(3, max(1.5, slot * 0.45))
        return Canvas { context, _ in
            for (index, peak) in peaks.enumerated() {
                let centerX = slot * (CGFloat(index) + 0.5)
                let barHeight = max(6, CGFloat(peak) * (height - 12))
                let rect = CGRect(
                    x: centerX - barWidth / 2,
                    y: (height - barHeight) / 2,
                    width: barWidth,
                    height: barHeight
                )
                let isSelected = centerX >= windowX && centerX <= windowX + windowWidth
                context.fill(
                    Path(roundedRect: rect, cornerRadius: barWidth / 2),
                    with: .color(isSelected ? .accentColor : Color(.systemGray3))
                )
            }
        }
        .frame(width: width, height: height)
    }

    /// VoiceOver 용 "0분 42초"
    static func spoken(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return "\(total / 60)분 \(total % 60)초"
    }
}

/// 고른 구간만 재생하는 미리 듣기. 다시 누르거나 구간 끝에 닿으면 멈춘다.
@Observable
final class ClipPreviewPlayer {
    private(set) var isPlaying = false
    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var stopTask: Task<Void, Never>?

    func play(_ url: URL, range: ClipRange) {
        stop()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            print("미리 듣기 오디오 세션 실패: \(error)")
        }
        let item = AVPlayerItem(url: url)
        item.forwardPlaybackEndTime = CMTime(seconds: range.end, preferredTimescale: 600)
        let player = AVPlayer(playerItem: item)
        self.player = player
        isPlaying = true
        stopTask = Task { [weak self] in
            await player.seek(
                to: CMTime(seconds: range.start, preferredTimescale: 600),
                toleranceBefore: .zero,
                toleranceAfter: .zero
            )
            guard !Task.isCancelled else { return }
            player.play()
            try? await Task.sleep(for: .seconds(range.duration + 0.3))
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }

    func stop() {
        stopTask?.cancel()
        stopTask = nil
        guard player != nil || isPlaying else { return }
        player?.pause()
        player = nil
        isPlaying = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
