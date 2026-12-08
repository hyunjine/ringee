import AlarmKit
import Foundation

/// 요리 타이머 실행에 붙는 AlarmKit 메타데이터.
/// 알람(`RingeeAlarmMetadata`)과 타입을 나눠, 위젯 익스텐션이 타이머 전용 Live Activity 를 따로 그린다.
nonisolated struct CookingTimerMetadata: AlarmMetadata {
    /// 실행을 시작한 모음 타이머 ID
    var timerID: UUID
    /// 표시 이름 (레이블이 비면 시간)
    var label: String
    /// 전체 시간 (초)
    var durationSeconds: Int
}
