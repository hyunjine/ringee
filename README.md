# 링링

출근 요일에 맞춰 울리는 알람과 요리 타이머를 한 곳에 담은 iOS 앱. AlarmKit 으로 등록해 앱을 닫아 두거나 무음 모드여도 시스템 알람처럼 울린다.

## 주요 기능

- **출근 알람** — 사무실 · 재택 요일을 나눠 두면 그날에 맞는 알람만 울린다. 한쪽 요일을 바꾸면 나머지 평일은 다른 쪽으로 자동으로 채워진다.
- **쉬는 날** — 달력에서 공휴일 · 휴가를 지정하면 그날은 출근 알람이 울리지 않는다. 그 달의 공휴일을 받아와 보여 주고, 매월 말일 저녁에 다음 달 지정을 알려 준다. 공휴일을 보려면 `Ringee/Resources/Secrets.plist` (커밋하지 않음) 의 `HOLIDAY_API_KEY` 에 공공데이터포털 특일 정보 인증키를 넣는다.
- **일반 알람** — 기본은 한 번만 울리고 꺼지며, 반복 요일 · 다시 알림 · 사운드를 고를 수 있다. 알람별 켜기/끄기 · 편집 · 삭제.
- **빠른 알람** — 5 · 10 · 20 · 30분 · 1시간 버튼을 누르면 정확히 그 시간 뒤에 한 번 울린다. 사운드는 한 번 골라 두면 계속 쓴다. 울릴 때 「다시 알림」 을 누르면 5분 뒤 다시 울리고, 완전히 끄면 목록에서 사라진다.
- **요리 타이머** — 자주 쓰는 요리 시간을 「내 요리」로 저장해 한 번에 시작한다. 여러 타이머를 동시에 돌리고 일시정지 · 정지할 수 있다.
- **내 알람 사운드** — 유튜브 링크나 mp3 · m4a · wav 주소에서 소리를 불러와 30초 구간을 골라 알람 사운드로 저장한다.
- **Live Activity** — 진행 중인 알람과 요리 타이머가 잠금 화면 · Dynamic Island 에 보인다.

## 스크린샷

<table>
  <tr>
    <td align="center"><img src="docs/screenshots/alarm-list.png" width="220" alt="알람 목록"><br>알람 목록</td>
    <td align="center"><img src="docs/screenshots/cooking-timers.png" width="220" alt="요리 타이머"><br>요리 타이머</td>
    <td align="center"><img src="docs/screenshots/timer-edit.png" width="220" alt="타이머 편집"><br>타이머 편집</td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/sound-picker.png" width="220" alt="사운드 선택"><br>사운드 선택</td>
    <td align="center"><img src="docs/screenshots/sound-link-import.png" width="220" alt="링크로 사운드 추가"><br>링크로 사운드 추가</td>
    <td align="center"><img src="docs/screenshots/sound-clip.png" width="220" alt="구간 선택"><br>구간 선택</td>
  </tr>
</table>

## 기술 스택

- SwiftUI · iOS 26
- AlarmKit (알람 · 카운트다운 타이머) · ActivityKit / WidgetKit (Live Activity)
- [YouTubeKit](https://github.com/alexeichhorn/YouTubeKit) (유튜브 링크에서 소리 추출)
- [Tuist](https://tuist.dev) 4 (프로젝트 생성 · 의존성)

## 빌드

Xcode 26 이상과 [mise](https://mise.jdx.dev) (또는 Homebrew 로 설치한 Tuist) 가 필요하다. Tuist 버전은 `.mise.toml` 에 고정돼 있다.

```sh
mise install          # Tuist 설치 (.mise.toml)
tuist install         # Swift Package 의존성 받기
tuist generate        # Ringee.xcworkspace 생성 후 열기
```

`*.xcodeproj` · `*.xcworkspace` 는 생성물이라 커밋하지 않는다. `Project.swift` 를 바꾸면 `tuist generate` 를 다시 실행한다.

## 브랜치 · 릴리즈

```text
작업 브랜치 ──PR──▶ develop/vX.Y.Z ──승격 PR──▶ release ──(자동)──▶ 태그 vX.Y.Z + GitHub Release
```

- `develop/vX.Y.Z` — 다음 출시 버전의 개발 브랜치이자 default branch. 모든 작업 PR 의 base.
- `release` — 출시된 코드. 승격 PR 이 머지되면 태그와 GitHub Release 가 자동으로 만들어진다.
- 사용자 노트는 승격 PR (`develop/vX.Y.Z → release`) 본문에 쓴다. 개발자 노트는 머지된 PR 라벨로 자동 분류된다.

자세한 흐름 · 버전 규칙 · CI 는 [`docs/release.md`](docs/release.md) 참고.
