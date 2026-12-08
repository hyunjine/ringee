import Foundation
import Observation

/// 요리 탭 "모음" 에 저장한 타이머 목록. 사용자가 정한 순서를 그대로 저장한다.
@Observable
final class CookingTimerStore {
    /// 저장한 타이머 (사용자가 정한 순서)
    private(set) var timers: [CookingTimer] = []

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let storageKey = "ringee.cookingTimers"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    func timer(id: CookingTimer.ID) -> CookingTimer? {
        timers.first { $0.id == id }
    }

    // MARK: - 모음 편집

    /// 모음 맨 뒤에 추가한다. 같은 ID 가 이미 있으면 그 자리의 값을 바꾼다.
    func add(_ timer: CookingTimer) {
        if let index = timers.firstIndex(where: { $0.id == timer.id }) {
            timers[index] = timer
        } else {
            timers.append(timer)
        }
        persist()
    }

    /// 같은 ID 의 타이머를 순서를 유지한 채 바꾼다. 진행 중인 타이머에는 다음 시작부터 적용된다. (#24)
    func update(_ timer: CookingTimer) {
        guard let index = timers.firstIndex(where: { $0.id == timer.id }) else { return }
        timers[index] = timer
        persist()
    }

    /// TODO: #25 — 삭제한 타이머가 진행 중이면 진행도 함께 정지한다.
    func delete(id: CookingTimer.ID) {
        timers.removeAll { $0.id == id }
        persist()
    }

    func delete(atOffsets offsets: IndexSet) {
        timers.remove(atOffsets: offsets)
        persist()
    }

    /// `List.onMove` 와 같은 의미로 순서를 바꾼다.
    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        timers.move(fromOffsets: source, toOffset: destination)
        persist()
    }

    // MARK: - 실행 (#25)

    // TODO: #25 — 진행 중 타이머 (AlarmKit 카운트다운 + Live Activity).
    // 시작 · 일시정지 · 재개 · 정지와 `running` 목록 (시작한 순서) 을 여기 또는 별도 저장소에 둔다.
    // 같은 타이머를 두 번 시작하면 따로 진행하므로, 진행 항목은 `CookingTimer.id` 가 아닌 자체 ID 를 가진다.

    // MARK: - Private

    private func load() {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([CookingTimer].self, from: data)
        else { return }
        timers = decoded
    }

    private func persist() {
        let data = try? JSONEncoder().encode(timers)
        defaults.set(data, forKey: storageKey)
    }
}
