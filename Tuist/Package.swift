// swift-tools-version: 6.0
import PackageDescription

#if TUIST
import struct ProjectDescription.PackageSettings

let packageSettings = PackageSettings(
    productTypes: [:]
)
#endif

let package = Package(
    name: "RingeeDependencies",
    dependencies: [
        // 유튜브 링크에서 오디오 스트림 주소를 기기에서 추출한다 (#52, 개인용 빌드).
        // 최신 태그 0.4.9 는 지금 유튜브 플레이어에서 서명 해독이 실패해, 그 뒤 수정(yt-ejs 0.9.0 · 8자리 sts)이
        // 들어간 main 커밋에 고정한다. 새 태그가 나오면 `exact:` 로 바꾼다.
        .package(url: "https://github.com/alexeichhorn/YouTubeKit", revision: "7618e15c0fe10c8b0aff86b7241cd90cbe447f35"),
    ]
)
