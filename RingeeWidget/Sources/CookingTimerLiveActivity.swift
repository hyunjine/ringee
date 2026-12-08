import ActivityKit
import AlarmKit
import SwiftUI
import WidgetKit

/// 요리 타이머 실행의 카운트다운 / 일시정지 상태를 잠금화면과 Dynamic Island 에 표시한다.
/// 일시정지 · 재개 버튼과 울림 화면은 AlarmKit 이 `AlarmPresentation` 으로 그린다.
struct CookingTimerLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AlarmAttributes<CookingTimerMetadata>.self) { context in
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "timer")
                    .font(.title2)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.title(context.attributes))
                        .font(.headline)
                        .lineLimit(1)
                    if case .paused = context.state.mode {
                        Text("일시정지됨")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                CountdownText(mode: context.state.mode)
                    .font(.system(size: 40, weight: .semibold, design: .rounded))
                    .foregroundStyle(.orange)
            }
            .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(Self.title(context.attributes), systemImage: "timer")
                        .lineLimit(1)
                        .foregroundStyle(.orange)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    CountdownText(mode: context.state.mode)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.orange)
                }
            } compactLeading: {
                Image(systemName: "timer")
                    .foregroundStyle(.orange)
            } compactTrailing: {
                CountdownText(mode: context.state.mode)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: 52)
            } minimal: {
                Image(systemName: "timer")
                    .foregroundStyle(.orange)
            }
        }
    }

    private static func title(_ attributes: AlarmAttributes<CookingTimerMetadata>) -> String {
        attributes.metadata?.label ?? String(localized: attributes.presentation.alert.title)
    }
}

/// 카운트다운이면 초 단위로 줄어드는 시간, 일시정지면 멈춘 남은 시간을 보여 준다.
private struct CountdownText: View {
    let mode: AlarmPresentationState.Mode

    var body: some View {
        switch mode {
        case .countdown(let countdown):
            Text(timerInterval: Date.now...countdown.fireDate, countsDown: true)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        case .paused(let paused):
            Text(Self.text(paused.totalCountdownDuration - paused.previouslyElapsedDuration))
                .monospacedDigit()
        case .alert:
            Text("0:00")
                .monospacedDigit()
        @unknown default:
            EmptyView()
        }
    }

    private static func text(_ remaining: TimeInterval) -> String {
        let total = max(0, Int(remaining.rounded(.up)))
        let h = total / 3600
        let m = total % 3600 / 60
        let s = total % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%d:%02d", m, s)
    }
}
