import Foundation
import OSLog
import YouTubeKit

/// 링크로 불러오다 생긴 오류. 화면에는 `errorDescription` 을 그대로 보여 준다.
nonisolated enum SoundImportError: LocalizedError, Equatable {
    /// 링크가 아니거나, 지원하지 않는 링크 · 파일이거나, 소리를 추출하지 못함
    case unsupported
    /// 인터넷 연결 없음
    case offline

    var errorDescription: String? {
        switch self {
        case .unsupported: "이 링크에서 소리를 가져올 수 없어요."
        case .offline: "인터넷 연결을 확인해 주세요."
        }
    }

    /// 네트워크 오류 중 연결 문제는 `offline`, 나머지는 `unsupported`.
    static func from(_ error: any Error) -> SoundImportError {
        if let error = error as? SoundImportError { return error }
        let offlineCodes: Set<URLError.Code> = [
            .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed,
            .internationalRoamingOff, .timedOut, .cannotConnectToHost,
        ]
        if let urlError = error as? URLError, offlineCodes.contains(urlError.code) { return .offline }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain,
           offlineCodes.contains(URLError.Code(rawValue: nsError.code)) {
            return .offline
        }
        return .unsupported
    }
}

/// 붙여 넣은 링크의 종류
nonisolated enum SoundLink: Equatable, Sendable {
    case youtube(URL)
    /// mp3 · m4a · wav 파일 주소
    case audioFile(URL)

    static let audioExtensions: Set<String> = ["mp3", "m4a", "wav"]
    private static let youtubeHosts: Set<String> = [
        "youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com", "youtu.be", "www.youtu.be",
    ]

    /// 앞뒤 공백을 지우고 링크 종류를 정한다. 지원하지 않으면 nil.
    init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed) else { return nil }
        if components.scheme == nil {
            // "youtu.be/abc" 처럼 스킴 없이 붙여 넣은 경우
            guard let withScheme = URLComponents(string: "https://" + trimmed) else { return nil }
            components = withScheme
        }
        guard let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = components.host?.lowercased(), !host.isEmpty,
              let url = components.url
        else { return nil }
        if Self.youtubeHosts.contains(host) {
            self = .youtube(url)
        } else if Self.audioExtensions.contains(url.pathExtension.lowercased()) {
            self = .audioFile(url)
        } else {
            return nil
        }
    }
}

/// 링크에서 내려받은 오디오 (임시 폴더)
nonisolated struct LoadedAudio: Hashable, Sendable {
    let fileURL: URL
    let title: String
    let duration: TimeInterval
}

/// 링크에서 오디오를 내려받는다. 유튜브는 YouTubeKit 으로 기기에서 오디오 스트림 주소를 추출한다 (#52).
nonisolated struct SoundImporter: Sendable {
    var session: URLSession = .shared

    private static let log = Logger(subsystem: "com.hyunjine.ringee", category: "SoundImporter")

    /// 불러온 오디오를 두는 임시 폴더
    static var workingDirectory: URL {
        URL.temporaryDirectory.appending(path: "RingeeSoundImport", directoryHint: .isDirectory)
    }

    @concurrent func load(_ text: String) async throws -> LoadedAudio {
        guard let link = SoundLink(text) else { throw SoundImportError.unsupported }
        do {
            switch link {
            case .youtube(let url):
                return try await loadYouTube(url)
            case .audioFile(let url):
                let fileName = url.deletingPathExtension().lastPathComponent
                let title = (fileName.removingPercentEncoding ?? fileName)
                    .replacingOccurrences(of: "_", with: " ")
                return try await download(url, fileExtension: url.pathExtension.lowercased(), title: title)
            }
        } catch {
            Self.log.error("링크에서 소리를 불러오지 못함: \(String(describing: error), privacy: .public)")
            throw SoundImportError.from(error)
        }
    }

    @concurrent private func loadYouTube(_ url: URL) async throws -> LoadedAudio {
        let video = YouTube(url: url, methods: [.local])
        guard !video.videoID.isEmpty else { throw SoundImportError.unsupported }
        let streams = try await video.streams
        let audioStreams = streams.filterAudioOnly()
        // AVFoundation 이 읽을 수 있는 m4a(AAC) 만, 기기에서 재생 가능한 것 · 높은 비트레이트 순으로 시도한다.
        let candidates = audioStreams
            .filter { $0.fileExtension == .m4a }
            .sorted {
                ($0.isNativelyPlayable ? 1 : 0, $0.bitrate ?? 0) > ($1.isNativelyPlayable ? 1 : 0, $1.bitrate ?? 0)
            }
        guard !candidates.isEmpty else {
            Self.log.error("유튜브 m4a 오디오 스트림 없음 (스트림 \(streams.count)개, 오디오 \(audioStreams.count)개)")
            throw SoundImportError.unsupported
        }
        let metadataTitle = (try? await video.metadata)?.title ?? ""
        let title = metadataTitle.isEmpty ? "유튜브 사운드" : metadataTitle
        var lastError: any Error = SoundImportError.unsupported
        for stream in candidates.prefix(3) {
            do {
                // 프리롤 광고가 있는 영상은 광고 시간이 지나기 전까지 스트림 주소가 403 을 돌려준다.
                try await stream.waitUntilAvailable()
                return try await download(stream.url, fileExtension: "m4a", title: title)
            } catch {
                lastError = error
                if SoundImportError.from(error) == .offline { break }
            }
        }
        throw lastError
    }

    private func download(_ url: URL, fileExtension: String, title: String) async throws -> LoadedAudio {
        let directory = Self.workingDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appending(path: "\(UUID().uuidString).\(fileExtension)")
        let (temporary, response) = try await session.download(for: URLRequest(url: url))
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            try? FileManager.default.removeItem(at: temporary)
            Self.log.error("내려받기 실패: HTTP \(http.statusCode)")
            throw SoundImportError.unsupported
        }
        try FileManager.default.moveItem(at: temporary, to: destination)
        do {
            let duration = try await AudioClipConverter.duration(of: destination)
            return LoadedAudio(fileURL: destination, title: title, duration: duration)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            Self.log.error("내려받은 파일을 오디오로 읽지 못함")
            throw SoundImportError.unsupported
        }
    }
}
