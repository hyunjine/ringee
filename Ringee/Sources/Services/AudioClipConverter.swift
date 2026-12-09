import AVFoundation
import CoreMedia

/// 불러온 오디오 파일(mp3 · m4a · wav · 유튜브 m4a)을 읽어 길이 · 파형을 구하고,
/// 고른 구간을 AlarmKit 이 재생할 수 있는 LPCM caf 로 저장한다 (#52).
nonisolated enum AudioClipConverter {
    enum ConversionError: Error, Equatable {
        /// 오디오 트랙이 없거나 읽을 수 없는 파일
        case unreadable
        case writeFailed
    }

    static let outputSampleRate: Double = 44_100
    static let outputChannels: AVAudioChannelCount = 2
    /// 파형 계산용 샘플레이트 (AVAssetReader 최소값 8kHz. 막대 56개에는 충분하다)
    private static let waveformSampleRate: Double = 8_000

    /// 오디오 길이 (초). 오디오 트랙이 없으면 `unreadable`.
    /// 유튜브의 조각난(DASH) m4a 는 AVAsset 의 길이가 실제보다 길게 나올 수 있어,
    /// 실제 프레임 수(AVAudioFile)로 읽을 수 있으면 그 값을 쓴다.
    @concurrent static func duration(of url: URL) async throws -> TimeInterval {
        let asset = AVURLAsset(url: url)
        let tracks = try? await asset.loadTracks(withMediaType: .audio)
        guard let tracks, !tracks.isEmpty,
              let assetDuration = try? await asset.load(.duration).seconds,
              assetDuration.isFinite, assetDuration > 0
        else { throw ConversionError.unreadable }
        if let file = try? AVAudioFile(forReading: url), file.length > 0, file.fileFormat.sampleRate > 0 {
            return Double(file.length) / file.fileFormat.sampleRate
        }
        return assetDuration
    }

    /// 실제 소리 크기로 계산한 막대 `barCount` 개의 높이 (0…1, 가장 큰 막대가 1).
    @concurrent static func waveform(of url: URL, barCount: Int = 56) async throws -> [Float] {
        let total = try await duration(of: url)
        let totalFrames = max(1, Int(total * waveformSampleRate))
        let framesPerBar = max(1, Int((Double(totalFrames) / Double(barCount)).rounded(.up)))
        var peaks = [Float](repeating: 0, count: barCount)
        var frameIndex = 0
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: waveformSampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        try await readSamples(of: url, timeRange: nil, settings: settings) { sampleBuffer in
            guard let block = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
            let count = CMBlockBufferGetDataLength(block) / MemoryLayout<Float>.size
            guard count > 0 else { return }
            var samples = [Float](repeating: 0, count: count)
            let status = samples.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
            }
            guard status == noErr else { return }
            for sample in samples {
                let bar = min(barCount - 1, frameIndex / framesPerBar)
                peaks[bar] = max(peaks[bar], abs(sample))
                frameIndex += 1
            }
        }
        return normalized(peaks)
    }

    /// 가장 큰 값을 1 로 맞춘다. 조용한 구간도 보이도록 최소 0.08.
    static func normalized(_ peaks: [Float]) -> [Float] {
        let maxPeak = peaks.max() ?? 0
        guard maxPeak > 0 else { return peaks.map { _ in 0.08 } }
        return peaks.map { max(0.08, $0 / maxPeak) }
    }

    /// `source` 의 `range` 구간을 44.1kHz · 16bit · 스테레오 LPCM caf 로 `destination` 에 저장한다.
    /// 임시 파일에 먼저 쓰고 끝나면 옮기므로, 실패해도 `destination` 에 깨진 파일이 남지 않는다.
    /// - Returns: 실제로 저장한 길이 (초)
    @discardableResult
    @concurrent static func exportClip(from source: URL, range: ClipRange, to destination: URL) async throws -> TimeInterval {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: outputSampleRate,
            AVNumberOfChannelsKey: outputChannels,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: outputSampleRate,
            channels: outputChannels,
            interleaved: true
        ) else { throw ConversionError.writeFailed }

        let fileManager = FileManager.default
        try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temporary = destination.deletingLastPathComponent()
            .appending(path: ".\(UUID().uuidString).caf")
        defer { try? fileManager.removeItem(at: temporary) }

        let file: AVAudioFile
        do {
            file = try AVAudioFile(forWriting: temporary, settings: settings, commonFormat: .pcmFormatInt16, interleaved: true)
        } catch {
            throw ConversionError.writeFailed
        }
        let timeRange = CMTimeRange(
            start: CMTime(seconds: range.start, preferredTimescale: 44_100),
            end: CMTime(seconds: range.end, preferredTimescale: 44_100)
        )
        var written: AVAudioFramePosition = 0
        try await readSamples(of: source, timeRange: timeRange, settings: settings) { sampleBuffer in
            let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))
            guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return }
            buffer.frameLength = frames
            let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
                sampleBuffer, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList
            )
            guard status == noErr else { throw ConversionError.writeFailed }
            try file.write(from: buffer)
            written += AVAudioFramePosition(frames)
        }
        file.close()
        guard written > 0 else { throw ConversionError.unreadable }
        if fileManager.fileExists(atPath: destination.path(percentEncoded: false)) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.moveItem(at: temporary, to: destination)
        return Double(written) / outputSampleRate
    }

    /// 첫 오디오 트랙을 `settings` 형식의 PCM 으로 디코딩해 버퍼마다 `handler` 를 부른다.
    private static func readSamples(
        of url: URL,
        timeRange: CMTimeRange?,
        settings: [String: Any],
        handler: (CMSampleBuffer) throws -> Void
    ) async throws {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first else {
            throw ConversionError.unreadable
        }
        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            throw ConversionError.unreadable
        }
        if let timeRange { reader.timeRange = timeRange }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw ConversionError.unreadable }
        reader.add(output)
        guard reader.startReading() else { throw ConversionError.unreadable }
        while let sampleBuffer = output.copyNextSampleBuffer() {
            try handler(sampleBuffer)
        }
        if reader.status == .failed { throw ConversionError.unreadable }
    }
}
