import SwiftUI
import WidgetKit

@main
struct CamundaCompanionWidgetBundle: WidgetBundle {
    var body: some Widget {
        PendingTasksWidget()
        PendingTasksLiveActivity()
    }
}
