import SwiftUI

/// 요리 탭. 자주 쓰는 타이머를 "내 요리" 에 저장해 두고 ▶ 로 바로 시작한다.
/// 오른쪽 위 + 로 새 타이머를 추가하고, 행을 누르면 편집한다.
struct CookingListView: View {
    /// 추가 · 편집 시트에 넘길 대상
    enum EditorRoute: Identifiable, Hashable {
        case add
        case edit(CookingTimer)

        var id: String {
            switch self {
            case .add: "add"
            case .edit(let timer): timer.id.uuidString
            }
        }
    }

    @Environment(CookingTimerStore.self) private var store
    @State private var editorRoute: EditorRoute?
    /// 시작 · 일시정지 실패 메시지
    @State private var runErrorMessage: String?

    var body: some View {
        NavigationStack {
            list
            .glassNavigationTitle("요리")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    addButton
                }
                .sharedBackgroundVisibility(.hidden)
            }
            .sheet(item: $editorRoute) { route in
                CookingTimerEditView(route: route)
            }
            .alert(
                "타이머를 실행할 수 없습니다",
                isPresented: Binding(
                    get: { runErrorMessage != nil },
                    set: { if !$0 { runErrorMessage = nil } }
                )
            ) {
                Button("확인", role: .cancel) {}
            } message: {
                Text(runErrorMessage ?? "")
            }
        }
        .task {
            store.startObserving()
            #if DEBUG
            presentDesignCheckSheet()
            #endif
        }
    }

    /// 디자인: 44pt 파란 Prominent 글래스 원 + 19pt Semibold plus (알람 탭 + 와 같은 모양).
    private var addButton: some View {
        Button {
            editorRoute = .add
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .glassEffect(.regular.tint(.blue).interactive(), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("타이머 추가")
    }

    #if DEBUG
    /// `-cookingDesignCheckSheet add|edit` 로 실행하면 추가 · 편집 시트를 바로 연다 (디자인 확인용).
    private func presentDesignCheckSheet() {
        switch UserDefaults.standard.string(forKey: "cookingDesignCheckSheet") {
        case "add": editorRoute = .add
        case "edit": store.timers.first.map { editorRoute = .edit($0) }
        default: break
        }
    }
    #endif

    private var list: some View {
        List {
            if store.showsRunningSection {
                runningSection
            }
            timersSection
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(20)
        .contentMargins(.top, 0, for: .scrollContent)
        .environment(\.defaultMinListRowHeight, 0)
    }

    /// 진행 중 실행 (시작한 순서). 비어 있으면 빈 상태를 보여 준다.
    private var runningSection: some View {
        Section {
            if store.runs.isEmpty {
                RingeeContentUnavailableView("진행 중인 타이머 없음", systemImage: "timer")
                    .cookingClearRow()
            } else {
                ForEach(store.runs) { run in
                    CookingTimerRunRow(run: run) {
                        togglePause(run)
                    } onStop: {
                        withAnimation { store.stop(run.id) }
                    }
                    .listRowInsets(EdgeInsets(top: 20, leading: 20, bottom: 20, trailing: 20))
                }
            }
        } header: {
            CookingSectionHeader(title: "진행 중")
        }
    }

    /// 저장한 타이머. 비어 있으면 섹션 대신 "저장된 타이머 없음" 빈 상태와 추가 버튼을 보여 준다. (#44)
    @ViewBuilder
    private var timersSection: some View {
        if store.timers.isEmpty {
            Section {
                emptyTimersView
                    .padding(.horizontal, 20)
                    .padding(.top, 60)
                    .padding(.bottom, 20)
                    .cookingClearRow()
            }
        } else {
            Section {
                ForEach(store.timers) { timer in
                    CookingTimerRow(timer: timer) {
                        editorRoute = .edit(timer)
                    } onStart: {
                        start(timer)
                    }
                    .listRowInsets(EdgeInsets(top: 10, leading: 20, bottom: 10, trailing: 16))
                }
                .onDelete { store.delete(atOffsets: $0) }
                .onMove { store.move(fromOffsets: $0, toOffset: $1) }
            } header: {
                CookingSectionHeader(title: "내 요리")
            }
        }
    }

    /// 디자인: 시스템 Content Unavailable 처럼 파란 Prominent 글래스 캡슐 버튼으로 추가 시트를 연다 (오른쪽 위 + 와 같은 동작).
    private var emptyTimersView: some View {
        RingeeContentUnavailableView(
            "저장된 타이머 없음",
            systemImage: "timer",
            description: "라면, 달걀처럼 자주 만드는 요리 시간을 저장해 두면 한 번에 시작할 수 있어요."
        ) {
            Button("타이머 추가") {
                editorRoute = .add
            }
            .buttonStyle(.glassProminent)
            .font(.system(size: 17, weight: .medium))
        }
    }

    private func start(_ timer: CookingTimer) {
        Task {
            do {
                try await store.start(timer)
            } catch {
                runErrorMessage = error.localizedDescription
            }
        }
    }

    private func togglePause(_ run: CookingTimerRun) {
        do {
            if run.isPaused {
                try store.resume(run.id)
            } else {
                try store.pause(run.id)
            }
        } catch {
            runErrorMessage = error.localizedDescription
        }
    }
}

/// 섹션 제목 "진행 중" · "내 요리". 카드 왼쪽 끝에 맞춘 굵은 22pt.
private struct CookingSectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 22, weight: .bold))
            .tracking(-0.08)
            .foregroundStyle(Color(.label))
            .textCase(nil)
            .frame(maxWidth: .infinity, minHeight: 33, alignment: .bottomLeading)
            .padding(.bottom, 6)
            .listRowInsets(EdgeInsets())
            .accessibilityAddTraits(.isHeader)
    }
}

private extension View {
    /// 카드 배경 · 구분선 없이 섹션 폭 그대로 쓰는 행
    func cookingClearRow() -> some View {
        listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

/// 내 요리 한 줄 (Ringee/Cooking Row). 이름 · 시간 · 32pt ▶. 행을 누르면 편집하고, ▶ 로 시작한다.
private struct CookingTimerRow: View {
    let timer: CookingTimer
    let onTap: () -> Void
    let onStart: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onTap) {
                HStack(spacing: 12) {
                    Text(timer.displayName)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(timer.timeText)
                        .monospacedDigit()
                        .foregroundStyle(Color(uiColor: .secondaryLabel))
                }
                .font(.body)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(timer.displayName), \(timer.durationText)")
            .accessibilityHint("편집")

            Button(action: onStart) {
                Image(systemName: "play.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.tint(.accentColor).interactive(), in: .circle)
            .accessibilityLabel("\(timer.displayName) 타이머 시작")
        }
    }
}

/// 진행 중 한 줄 (Ringee/Timer Row · Running). 레이블 · 남은 시간 · 전체 시간 · 일시정지(재개) · 정지 · 진행 바.
private struct CookingTimerRunRow: View {
    let run: CookingTimerRun
    let onTogglePause: () -> Void
    let onStop: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(run.label)
                        .font(.title2)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    remainingText
                        .font(.system(size: 48, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.orange)
                    Text(run.compactDurationText)
                        .font(.system(size: 15))
                        .foregroundStyle(Color(uiColor: .secondaryLabel))
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 12) {
                    Button(action: onTogglePause) {
                        Image(systemName: run.isPaused ? "play.fill" : "pause.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 50, height: 50)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .disabled(run.isAlerting)
                    .accessibilityLabel(run.isPaused ? "\(run.label) 재개" : "\(run.label) 일시정지")

                    Button(action: onStop) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 50, height: 50)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.tint(.orange).interactive(), in: .circle)
                    .accessibilityLabel("\(run.label) 정지")
                }
            }

            progressBar
        }
    }

    /// 카운트다운 중이면 초마다 줄어들고, 일시정지 · 울림 중이면 멈춘 값을 보여 준다.
    @ViewBuilder
    private var remainingText: some View {
        if let interval = run.runningInterval {
            Text(timerInterval: interval, countsDown: true)
        } else {
            Text(CookingTimer.timeText(seconds: run.remainingSeconds(at: .now)))
        }
    }

    /// 4pt 회색 트랙 위 주황 진행 바. 카운트다운 중에는 시간에 따라 채운다.
    @ViewBuilder
    private var progressBar: some View {
        if run.runningInterval != nil {
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                CookingProgressBar(progress: run.progress(at: context.date))
            }
        } else {
            CookingProgressBar(progress: run.progress(at: .now))
        }
    }
}

private struct CookingProgressBar: View {
    let progress: Double

    var body: some View {
        Capsule()
            .fill(Color(.systemFill))
            .frame(height: 4)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule()
                        .fill(.orange)
                        .frame(width: proxy.size.width * min(max(progress, 0), 1))
                        .animation(.linear(duration: 0.5), value: progress)
                }
            }
            .accessibilityHidden(true)
    }
}

#if DEBUG
extension CookingTimer {
    static let previewSamples: [CookingTimer] = [
        CookingTimer(label: "너구리", minutes: 5),
        CookingTimer(label: "반숙 달걀", minutes: 7),
        CookingTimer(label: "파스타면", minutes: 9),
        CookingTimer(label: "만두 (전자레인지)", minutes: 3),
    ]
}

extension CookingTimerStore {
    /// 저장소를 건드리지 않는 미리보기용 저장소
    static func preview(_ timers: [CookingTimer] = CookingTimer.previewSamples) -> CookingTimerStore {
        let suite = "ringee.preview.\(UUID().uuidString)"
        let store = CookingTimerStore(defaults: UserDefaults(suiteName: suite) ?? .standard)
        timers.forEach(store.add)
        return store
    }
}
#endif

#Preview("모음") {
    CookingListView()
        .environment(CookingTimerStore.preview())
}

#Preview("빈 상태") {
    CookingListView()
        .environment(CookingTimerStore.preview([]))
}

#if DEBUG
extension RingeeApp {
    /// `-cookingDesignCheck running|idle|empty` 로 실행하면 디자인 확인용 샘플로 요리 탭을 채운다.
    /// 실제 저장소를 건드리지 않도록 임시 UserDefaults 를 쓴다.
    static func makeCookingStore() -> CookingTimerStore {
        guard let mode = UserDefaults.standard.string(forKey: "cookingDesignCheck") else {
            return CookingTimerStore()
        }
        let defaults = UserDefaults(suiteName: "ringee.designCheck.\(UUID().uuidString)") ?? .standard
        let store = CookingTimerStore(defaults: defaults)
        let timers = mode == "empty" ? [] : CookingTimer.previewSamples
        var runs: [CookingTimerRun] = []
        if mode == "running" {
            // 3분30초 중 2:41 남은 상태
            let started = Date.now.addingTimeInterval(-49)
            runs = [CookingTimerRun(timer: CookingTimer(label: "라벨", minutes: 3, seconds: 30), startedAt: started)]
        }
        store.seedForDesignCheck(timers: timers, runs: runs)
        return store
    }
}
#else
extension RingeeApp {
    static func makeCookingStore() -> CookingTimerStore { CookingTimerStore() }
}
#endif
