import AlarmKit
import Foundation
import SwiftUI

/// 요리 타이머 실행을 시스템 타이머로 등록 · 조작한다.
/// `CookingTimerStore` 는 이 프로토콜에만 의존해, 단위 테스트에서는 가짜 구현을 넣는다.
protocol CookingTimerScheduling: AnyObject {
    /// `run` 을 남은 시간 뒤에 울리는 카운트다운으로 등록한다.
    func schedule(_ run: CookingTimerRun) async throws
    func pause(id: CookingTimerRun.ID) throws
    func resume(id: CookingTimerRun.ID) throws
    /// 카운트다운 · 일시정지 · 울리는 중 어느 상태든 실행을 끝낸다.
    func stop(id: CookingTimerRun.ID)
    /// 지금 등록된 시스템 알람의 상태. 읽을 수 없으면 nil (이때는 실행 목록을 건드리지 않는다).
    func currentStates() -> [UUID: Alarm.State]?
    /// 시스템 알람 목록이 바뀔 때마다 전체 상태를 내보낸다.
    func stateUpdates() -> AsyncStream<[UUID: Alarm.State]>
}

/// AlarmKit 카운트다운 타이머로 등록한다. 앱이 백그라운드여도 지정한 사운드로 울리고,
/// 카운트다운 · 일시정지 · 울림 상태가 Live Activity (`CookingTimerLiveActivity`) 로 보인다.
///
/// AlarmKit 은 알람과 타이머를 한 목록으로 내보내므로 ID 로 구분한다.
/// `CookingTimerStore` 는 자기 실행 ID 만 보고, `AlarmStore` 는 자기 알람 ID 만 본다.
/// 단, `AlarmStore` 는 주인 없는 알람을 취소하므로 실행은 반드시 `.timer` 로 (`schedule` 없이) 등록한다.
/// 울릴 시각이 없는 것은 요리 타이머로 보고 취소하지 않는다 (`AlarmStore.orphanedAlarmIDs`, #72).
final class AlarmKitCookingTimerScheduler: CookingTimerScheduling {
    enum SchedulerError: LocalizedError {
        case notAuthorized

        var errorDescription: String? {
            switch self {
            case .notAuthorized: "알람 권한이 없습니다. 설정에서 알람 권한을 허용해 주세요."
            }
        }
    }

    private let manager = AlarmManager.shared

    func schedule(_ run: CookingTimerRun) async throws {
        try await ensureAuthorized()
        _ = try await AlarmManager.shared.schedule(id: run.id, configuration: Self.configuration(for: run))
    }

    func pause(id: CookingTimerRun.ID) throws {
        try manager.pause(id: id)
    }

    func resume(id: CookingTimerRun.ID) throws {
        try manager.resume(id: id)
    }

    func stop(id: CookingTimerRun.ID) {
        // 울리는 중이면 stop 으로 소리를 끄고, 카운트다운 · 일시정지 중이면 cancel 로 지운다.
        try? manager.stop(id: id)
        try? manager.cancel(id: id)
    }

    func currentStates() -> [UUID: Alarm.State]? {
        guard let alarms = try? manager.alarms else { return nil }
        return Self.states(alarms)
    }

    func stateUpdates() -> AsyncStream<[UUID: Alarm.State]> {
        let updates = manager.alarmUpdates
        return AsyncStream { continuation in
            let task = Task {
                for await alarms in updates {
                    continuation.yield(Self.states(alarms))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Private

    private nonisolated static func states(_ alarms: [Alarm]) -> [UUID: Alarm.State] {
        Dictionary(alarms.map { ($0.id, $0.state) }, uniquingKeysWith: { _, last in last })
    }

    private nonisolated static func configuration(for run: CookingTimerRun) -> AlarmManager.AlarmConfiguration<CookingTimerMetadata> {
        let title = LocalizedStringResource(stringLiteral: run.label)
        let presentation = AlarmPresentation(
            alert: makeAlert(title: title),
            countdown: AlarmPresentation.Countdown(
                title: title,
                pauseButton: AlarmButton(text: "일시정지", textColor: .orange, systemImageName: "pause.fill")
            ),
            paused: AlarmPresentation.Paused(
                title: title,
                resumeButton: AlarmButton(text: "재개", textColor: .orange, systemImageName: "play.fill")
            )
        )
        let attributes = AlarmAttributes<CookingTimerMetadata>(
            presentation: presentation,
            metadata: CookingTimerMetadata(timerID: run.timerID, label: run.label, durationSeconds: run.durationSeconds),
            tintColor: .orange
        )
        return .timer(
            duration: max(run.remaining(at: .now), 1),
            attributes: attributes,
            sound: run.sound.alertSound
        )
    }

    private nonisolated static func makeAlert(title: LocalizedStringResource) -> AlarmPresentation.Alert {
        if #available(iOS 26.1, *) {
            AlarmPresentation.Alert(title: title)
        } else {
            AlarmPresentation.Alert(
                title: title,
                stopButton: AlarmButton(text: "끄기", textColor: .white, systemImageName: "stop.circle")
            )
        }
    }

    private func ensureAuthorized() async throws {
        switch manager.authorizationState {
        case .authorized:
            return
        case .notDetermined:
            guard try await AlarmManager.shared.requestAuthorization() == .authorized else { throw SchedulerError.notAuthorized }
        case .denied:
            throw SchedulerError.notAuthorized
        @unknown default:
            throw SchedulerError.notAuthorized
        }
    }
}
