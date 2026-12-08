import Foundation

/// 타이머 추가 · 편집 시트의 편집 상태.
/// 처음 값(`original`)과 고치는 값(`timer`)을 함께 들고, 저장 가능 여부 · 변경 여부 · 제목을 계산한다.
nonisolated struct CookingTimerDraft: Equatable, Sendable {
    /// 빠른 추가 칩 (+10초 · +30초 · +1분 · +5분)
    enum QuickAdd: Int, CaseIterable, Identifiable, Sendable {
        case tenSeconds = 10
        case thirtySeconds = 30
        case oneMinute = 60
        case fiveMinutes = 300

        var id: Int { rawValue }
        var seconds: Int { rawValue }

        var title: String {
            switch self {
            case .tenSeconds: "+10초"
            case .thirtySeconds: "+30초"
            case .oneMinute: "+1분"
            case .fiveMinutes: "+5분"
            }
        }
    }

    /// 새 타이머 추가인지 (아니면 저장된 타이머 편집)
    let isNew: Bool
    /// 시트를 열 때의 값. 변경 여부 비교에 쓴다.
    let original: CookingTimer
    /// 휠 · 칩 · 레이블 · 사운드로 고치는 값
    var timer: CookingTimer

    /// 새 타이머. 0:00:00, 기본 사운드로 시작한다.
    init() {
        let timer = CookingTimer(durationSeconds: 0)
        self.isNew = true
        self.original = timer
        self.timer = timer
    }

    /// 저장된 타이머 편집. 저장된 값으로 시작한다.
    init(editing timer: CookingTimer) {
        self.isNew = false
        self.original = timer
        self.timer = timer
    }

    /// 시트 제목. 추가 모드는 "새 타이머", 편집 모드는 고치는 중인 레이블 (비면 시간)을 바로 반영한다.
    var title: String {
        isNew ? "새 타이머" : timer.displayName
    }

    /// 합계 0초면 저장할 수 없다.
    var canSave: Bool { timer.isValid }

    /// 저장될 값 (레이블 앞뒤 공백 제거)
    var result: CookingTimer {
        var result = timer
        result.label = timer.label.trimmingCharacters(in: .whitespacesAndNewlines)
        return result
    }

    /// 열었을 때와 달라졌는지. 레이블 앞뒤 공백만 바뀐 건 변경으로 보지 않는다.
    var hasChanges: Bool { result != original }

    mutating func quickAdd(_ chip: QuickAdd) {
        timer.add(seconds: chip.seconds)
    }
}
