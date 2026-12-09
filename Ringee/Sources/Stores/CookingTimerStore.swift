import AlarmKit
import Foundation
import Observation

/// 요리 탭 "모음" 에 저장한 타이머 목록과 "진행 중" 실행 목록.
/// 모음은 사용자가 정한 순서를, 실행은 시작한 순서를 따른다.
@Observable
final class CookingTimerStore {
    /// 저장한 타이머 (사용자가 정한 순서)
    private(set) var timers: [CookingTimer] = []
    /// 진행 중인 실행 (시작한 순서). 같은 타이머를 여러 번 시작하면 따로 들어간다.
    private(set) var runs: [CookingTimerRun] = []

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let storageKey = "ringee.cookingTimers"
    @ObservationIgnored private let runsStorageKey = "ringee.cookingTimerRuns"
    @ObservationIgnored private let scheduler: any CookingTimerScheduling
    @ObservationIgnored private var observationTask: Task<Void, Never>?
    /// 시작했지만 아직 AlarmKit 상태에서 본 적 없는 실행. 등록 전에 만들어진 상태 목록이 늦게 도착해도 지우지 않는다.
    @ObservationIgnored private var unconfirmedRunIDs: Set<CookingTimerRun.ID> = []

    init(
        defaults: UserDefaults = .standard,
        scheduler: (any CookingTimerScheduling)? = nil
    ) {
        self.defaults = defaults
        self.scheduler = scheduler ?? AlarmKitCookingTimerScheduler()
        load()
        loadRuns()
        if let states = self.scheduler.currentStates() {
            applyAlarmStates(states)
        }
    }

    /// "진행 중" 섹션을 보일지. 저장한 타이머가 하나도 없으면 숨기고 "내 요리" 빈 상태만 보여 준다. (#44)
    /// 남아 있는 실행이 있으면 (저장소 밖에서 지워진 경우 등) 숨기지 않는다.
    var showsRunningSection: Bool {
        !timers.isEmpty || !runs.isEmpty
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

    /// 모음에서 지운다. 그 타이머로 시작한 실행도 함께 정지한다.
    func delete(id: CookingTimer.ID) {
        timers.removeAll { $0.id == id }
        persist()
        stopRuns(of: id)
    }

    func delete(atOffsets offsets: IndexSet) {
        let removedIDs = offsets.map { timers[$0].id }
        timers.remove(atOffsets: offsets)
        persist()
        removedIDs.forEach(stopRuns(of:))
    }

    /// `List.onMove` 와 같은 의미로 순서를 바꾼다.
    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        timers.move(fromOffsets: source, toOffset: destination)
        persist()
    }

    /// `sound` 를 쓰는 모음 타이머를 모두 `replacement` 로 바꾼다 (내 사운드를 지울 때, #52).
    /// 이미 진행 중인 실행은 시작할 때의 사운드를 그대로 둔다.
    func replaceSound(_ sound: AlarmSound, with replacement: AlarmSound) {
        guard timers.contains(where: { $0.sound == sound }) else { return }
        for index in timers.indices where timers[index].sound == sound {
            timers[index].sound = replacement
        }
        persist()
    }

    // MARK: - 실행 (#25)

    /// AlarmKit 상태 변경(울림 · 끄기 · Live Activity 에서 일시정지 · 재개)을 구독한다. 여러 번 불러도 한 번만 구독한다.
    func startObserving() {
        guard observationTask == nil else { return }
        let updates = scheduler.stateUpdates()
        observationTask = Task { [weak self] in
            for await states in updates {
                self?.applyAlarmStates(states)
            }
        }
    }

    func run(id: CookingTimerRun.ID) -> CookingTimerRun? {
        runs.first { $0.id == id }
    }

    /// 타이머를 시작해 "진행 중" 에 추가한다. 시스템 타이머 등록에 실패하면 추가하지 않고 에러를 던진다.
    @discardableResult
    func start(_ timer: CookingTimer, at date: Date = .now) async throws -> CookingTimerRun? {
        guard timer.isValid else { return nil }
        let run = CookingTimerRun(timer: timer, startedAt: date)
        try await scheduler.schedule(run)
        unconfirmedRunIDs.insert(run.id)
        runs.append(run)
        runs = runs.sortedByStart()
        persistRuns()
        return run
    }

    /// 카운트다운 중인 실행을 일시정지한다.
    func pause(_ id: CookingTimerRun.ID, at date: Date = .now) throws {
        guard let index = runs.firstIndex(where: { $0.id == id }),
              case .running = runs[index].state
        else { return }
        try scheduler.pause(id: id)
        runs[index].pause(at: date)
        persistRuns()
    }

    /// 일시정지한 실행을 남은 시간부터 다시 카운트다운한다.
    func resume(_ id: CookingTimerRun.ID, at date: Date = .now) throws {
        guard let index = runs.firstIndex(where: { $0.id == id }),
              runs[index].isPaused
        else { return }
        try scheduler.resume(id: id)
        runs[index].resume(at: date)
        persistRuns()
    }

    /// 실행을 끝내고 "진행 중" 에서 뺀다 (울리는 중이면 소리도 끈다).
    func stop(_ id: CookingTimerRun.ID) {
        scheduler.stop(id: id)
        runs.removeAll { $0.id == id }
        unconfirmedRunIDs.remove(id)
        persistRuns()
    }

    /// 모음 타이머 `timerID` 로 시작한 실행을 모두 정지한다. 모음에서 타이머를 지울 때 쓴다.
    func stopRuns(of timerID: CookingTimer.ID) {
        let ids = runs.filter { $0.timerID == timerID }.map(\.id)
        guard !ids.isEmpty else { return }
        ids.forEach(scheduler.stop(id:))
        runs.removeAll { ids.contains($0.id) }
        unconfirmedRunIDs.subtract(ids)
        persistRuns()
    }

    /// AlarmKit 의 알람 상태로 실행 목록을 맞춘다. 실행 ID 가 아닌 알람(알람 탭의 알람)은 무시한다.
    /// - 시스템에서 사라진 실행 (울린 뒤 끔, 시스템에서 취소) → 제거
    /// - Live Activity 에서 일시정지 · 재개 → 상태 반영
    /// - 0 도달 → 울리는 중
    func applyAlarmStates(_ states: [UUID: Alarm.State], at date: Date = .now) {
        var updated: [CookingTimerRun] = []
        for var run in runs {
            guard let state = states[run.id] else {
                if unconfirmedRunIDs.contains(run.id) { updated.append(run) }
                continue
            }
            unconfirmedRunIDs.remove(run.id)
            switch state {
            case .countdown:
                run.resume(at: date)
            case .paused:
                run.pause(at: date)
            case .alerting:
                run.state = .alerting
            case .scheduled:
                break
            @unknown default:
                break
            }
            updated.append(run)
        }
        guard updated != runs else { return }
        runs = updated
        persistRuns()
    }

    #if DEBUG
    /// 디자인 확인용 샘플 데이터. 시스템 타이머를 등록하지 않고 목록만 채운다 (저장하지 않음).
    func seedForDesignCheck(timers: [CookingTimer], runs: [CookingTimerRun]) {
        self.timers = timers
        self.runs = runs.sortedByStart()
        unconfirmedRunIDs.formUnion(runs.map(\.id))
    }
    #endif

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

    private func loadRuns() {
        guard let data = defaults.data(forKey: runsStorageKey),
              let decoded = try? JSONDecoder().decode([CookingTimerRun].self, from: data)
        else { return }
        runs = decoded.sortedByStart()
    }

    private func persistRuns() {
        let data = try? JSONEncoder().encode(runs)
        defaults.set(data, forKey: runsStorageKey)
    }
}
