import SwiftUI
import WidgetKit

@main
struct RingeeWidgetBundle: WidgetBundle {
    var body: some Widget {
        AlarmLiveActivity()
        CookingTimerLiveActivity()
    }
}
