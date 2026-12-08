import SwiftUI

/// 요리 탭. 자주 쓰는 타이머를 "모음" 에 저장해 두고 ▶ 로 바로 시작한다.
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
            Group {
                if store.timers.isEmpty && store.runs.isEmpty {
                    emptyView
                } else {
                    list
                }
            }
            .navigationTitle("요리")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("타이머 추가", systemImage: "plus") {
                        editorRoute = .add
                    }
                }
            }
            // TODO: #24 — `editorRoute` 로 타이머 추가 · 편집 시트를 띄운다.
            // .sheet(item: $editorRoute) { route in CookingTimerEditView(route: route) }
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
        .task { store.startObserving() }
    }

    private var list: some View {
        List {
            runningSection
            Section("모음") {
                ForEach(store.timers) { timer in
                    CookingTimerRow(timer: timer) {
                        editorRoute = .edit(timer)
                    } onStart: {
                        start(timer)
                    }
                }
                .onDelete { store.delete(atOffsets: $0) }
                .onMove { store.move(fromOffsets: $0, toOffset: $1) }
            }
        }
        .listStyle(.insetGrouped)
    }

    /// 진행 중 실행 (시작한 순서). 비어 있으면 빈 상태를 보여 준다.
    private var runningSection: some View {
        Section("진행 중") {
            if store.runs.isEmpty {
                ContentUnavailableView {
                    Label("진행 중인 타이머 없음", systemImage: "timer")
                } description: {
                    Text("모음에서 ▶ 버튼을 눌러 타이머를 시작해 보세요.")
                }
                .padding(.vertical, -8)
            } else {
                ForEach(store.runs) { run in
                    CookingTimerRunRow(run: run) {
                        togglePause(run)
                    } onStop: {
                        withAnimation { store.stop(run.id) }
                    }
                }
            }
        }
    }

    private var emptyView: some View {
        ContentUnavailableView {
            Label("저장된 타이머 없음", systemImage: "timer")
        } description: {
            Text("라면, 달걀처럼 자주 만드는 요리 시간을 저장해 두면 한 번에 시작할 수 있어요.")
        } actions: {
            Button("타이머 추가") { editorRoute = .add }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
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

/// 모음 한 줄. 왼쪽 영역을 누르면 편집하고, 오른쪽 ▶ 로 시작한다.
private struct CookingTimerRow: View {
    let timer: CookingTimer
    let onTap: () -> Void
    let onStart: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onTap) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(timer.displayName)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(timer.timeText)
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            Button(action: onStart) {
                Image(systemName: "play.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(.tint, in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(timer.displayName) 시작")
        }
        .padding(.vertical, 2)
    }
}

/// 진행 중 한 줄. 레이블 · 남은 시간 · 전체 시간 · 진행 바 · 일시정지(재개) · 정지.
private struct CookingTimerRunRow: View {
    let run: CookingTimerRun
    let onTogglePause: () -> Void
    let onStop: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(run.label)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    remainingText
                        .font(.system(size: 40, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.orange)
                    Text(run.compactDurationText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button(action: onTogglePause) {
                    Image(systemName: run.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .disabled(run.isAlerting)
                .accessibilityLabel(run.isPaused ? "\(run.label) 재개" : "\(run.label) 일시정지")

                Button(action: onStop) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.circle)
                .tint(.orange)
                .accessibilityLabel("\(run.label) 정지")
            }

            progressBar
                .tint(.orange)
        }
        .padding(.vertical, 4)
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

    @ViewBuilder
    private var progressBar: some View {
        if let interval = run.runningInterval {
            ProgressView(timerInterval: interval, countsDown: false) {
                EmptyView()
            } currentValueLabel: {
                EmptyView()
            }
        } else {
            ProgressView(value: run.progress(at: .now))
        }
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
