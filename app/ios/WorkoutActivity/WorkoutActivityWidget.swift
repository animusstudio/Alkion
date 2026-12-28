import SwiftUI
import WidgetKit

@main
struct WorkoutActivityBundle: WidgetBundle {
  var body: some Widget {
    WorkoutActivityWidget()
  }
}

struct WorkoutActivityWidget: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
      HStack {
        Text(context.state.name)
        Spacer()
        clock(context)
      }
      .padding()
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          Text(context.state.name)
        }
        DynamicIslandExpandedRegion(.trailing) {
          clock(context)
        }
      } compactLeading: {
        Image(systemName: "timer")
      } compactTrailing: {
        clock(context).frame(width: 52)
      } minimal: {
        Image(systemName: "timer")
      }
    }
  }

  private func clock(_ context: ActivityViewContext<WorkoutActivityAttributes>) -> Text {
    if let rest = context.state.rest(isStale: context.isStale) {
      return Text(timerInterval: rest, countsDown: true)
    }
    return Text(context.attributes.startedAt, style: .timer)
  }
}
