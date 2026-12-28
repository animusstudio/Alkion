import AppIntents
import SwiftUI
import WidgetKit

@main
struct WorkoutActivityBundle: WidgetBundle {
  var body: some Widget {
    WorkoutActivityWidget()
  }
}

/// The running workout on the lock screen and in the Dynamic Island. A tap
/// opens the app; `ios/Runner/IosWorkoutActivity.swift` tells Dart about it.
struct WorkoutActivityWidget: Widget {
  /// The open Dynamic Island cuts off what reaches into its round corners, also
  /// inside the margins that iOS gives it.
  private static let roundCorner: CGFloat = 8

  var body: some WidgetConfiguration {
    ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
      LockScreen(moment: Moment(context))
        .activityBackgroundTint(Color.black)
        .activitySystemActionForegroundColor(Color.white)
    } dynamicIsland: { context in
      let moment = Moment(context)
      return DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          Text(moment.headline)
            .font(.medium(17))
            .foregroundStyle(.white)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
            .padding(.leading, Self.roundCorner)
        }
        DynamicIslandExpandedRegion(.trailing) {
          WorkoutClock(moment: moment, size: 26)
            .padding(.trailing, Self.roundCorner)
        }
        DynamicIslandExpandedRegion(.bottom) {
          // With the buttons there is no room for the name; the lock screen
          // shows it.
          VStack(alignment: .leading, spacing: 6) {
            if moment.rest == nil, let subtitle = moment.subtitle {
              Text(subtitle)
                .font(.regular(13))
                .foregroundStyle(Color.quiet)
                .lineLimit(1)
            }
            NextExercise(moment: moment)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, Self.roundCorner)
          .dynamicTypeSize(...DynamicTypeSize.xLarge)
        }
      } compactLeading: {
        Sign(moment: moment)
      } compactTrailing: {
        WorkoutClock(moment: moment, size: 13)
      } minimal: {
        if moment.rest != nil {
          WorkoutClock(moment: moment, size: 12)
        } else {
          Sign(moment: moment)
        }
      }
      .keylineTint(Color.clock)
    }
  }
}

/// The three things there are to show: a rest that runs, one that is over, and
/// the workout between rests.
private struct Moment {
  let state: WorkoutActivityAttributes.ContentState
  let startedAt: Date
  let rest: ClosedRange<Date>?
  let restIsOver: Bool

  init(_ context: ActivityViewContext<WorkoutActivityAttributes>) {
    state = context.state
    startedAt = context.attributes.startedAt
    rest = context.state.rest(isStale: context.isStale)
    restIsOver = context.state.restIsOver(isStale: context.isStale)
  }

  var headline: String {
    if rest != nil { return state.restLabel }
    return restIsOver ? state.restEndLabel : state.name
  }

  /// The workout's name, unless it is the headline.
  var subtitle: String? {
    rest != nil || restIsOver ? state.name : nil
  }
}

/// iOS cuts off what is higher than 160 points. With the buttons this is about
/// 154 at the largest text allowed here.
private struct LockScreen: View {
  let moment: Moment

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          Text(moment.headline)
            .font(.medium(17))
            .foregroundStyle(.white)
          if let subtitle = moment.subtitle {
            Text(subtitle)
              .font(.regular(13))
              .foregroundStyle(Color.quiet)
          }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        Spacer(minLength: 0)
        WorkoutClock(moment: moment, size: 34)
          .frame(height: 40)
          .layoutPriority(1)
      }
      .accessibilityElement(children: .combine)
      NextExercise(moment: moment)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .dynamicTypeSize(...DynamicTypeSize.xLarge)
  }
}

/// A hairline, the next exercise and, during a rest, the buttons.
private struct NextExercise: View {
  let moment: Moment

  var body: some View {
    if let next = moment.state.next {
      Rectangle()
        .fill(Color.hairline)
        .frame(height: 1)
        .accessibilityHidden(true)
      Text(next)
        .font(.regular(15))
        .foregroundStyle(.white)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
    if moment.rest != nil {
      RestButtons(state: moment.state)
    }
  }
}

/// +30s and Skip rest. Before iOS 17 a Live Activity has no buttons, and
/// without a payload Dart could not tell which rest a tap meant.
private struct RestButtons: View {
  let state: WorkoutActivityAttributes.ContentState

  var body: some View {
    if #available(iOS 17.0, *), let action = state.action {
      HStack(spacing: 8) {
        Button(intent: AddRestIntent(payload: action)) {
          RestButtonLabel(text: state.addRestLabel)
        }
        Button(intent: SkipRestIntent(payload: action)) {
          RestButtonLabel(text: state.skipRestLabel)
        }
      }
      .buttonStyle(.plain)
    }
  }
}

/// The outlined button of the app (`outlinedButtonTheme` in
/// `lib/theme/app_theme.dart`).
private struct RestButtonLabel: View {
  let text: String

  var body: some View {
    Text(text)
      .font(.medium(15))
      .foregroundStyle(.white)
      .lineLimit(1)
      .minimumScaleFactor(0.8)
      .padding(.horizontal, 8)
      .frame(maxWidth: .infinity)
      .frame(height: 44)
      .overlay {
        RoundedRectangle(cornerRadius: 8).strokeBorder(Color.outline, lineWidth: 1)
      }
      .contentShape(Rectangle())
  }
}

/// Only for `WorkoutActivityIntents.swift` to compile here: iOS runs those
/// intents in the app, never in the extension.
enum RestButtonTaps {
  static func deliver(_ button: String, payload: String) async {}
}

/// The countdown of a rest, else the time since the start. iOS counts by itself
/// and gives such a text all the width there is, so the widest text it can
/// become sets the width.
private struct WorkoutClock: View {
  let moment: Moment
  let size: CGFloat

  var body: some View {
    Text(verbatim: widest)
      .hidden()
      .overlay(alignment: .trailing) {
        time.multilineTextAlignment(.trailing)
      }
      .font(.custom("SpaceMono-Regular", fixedSize: size))
      .monospacedDigit()
      .lineLimit(1)
      .minimumScaleFactor(0.5)
      .foregroundStyle(Color.clock)
  }

  private var time: Text {
    if let rest = moment.rest {
      return Text(timerInterval: rest, countsDown: true)
    }
    return Text(moment.startedAt, style: .timer)
  }

  private var widest: String {
    if let rest = moment.rest {
      let seconds = rest.upperBound.timeIntervalSince(rest.lowerBound)
      return seconds < 600 ? "0:00" : seconds < 3600 ? "00:00" : "0:00:00"
    }
    return Date().timeIntervalSince(moment.startedAt) < 36_000 ? "0:00:00" : "00:00:00"
  }
}

/// What stands for the workout where there is no room for words.
private struct Sign: View {
  let moment: Moment

  var body: some View {
    Group {
      if moment.rest != nil {
        Image(systemName: "timer").foregroundStyle(.white)
      } else if moment.restIsOver {
        Image(systemName: "checkmark").foregroundStyle(Color.clock)
      } else {
        Mark().fill(.white).frame(width: 20, height: 20)
      }
    }
    .accessibilityElement()
    .accessibilityLabel(Text(verbatim: moment.headline))
  }
}

/// Alkion's mark, the outline of Android's `ic_stat_alkion.xml` on its 24 by 24
/// canvas.
private struct Mark: Shape {
  private static let outline: [(x: CGFloat, y: CGFloat)] = [
    (12.47, 1.12), (14.13, 1.71), (17.56, 4.67), (22.05, 12.35), (22.76, 16.14),
    (23, 19.57), (21.94, 20.99), (20.4, 21.7), (17.8, 22.05), (16.97, 22.41),
    (14.6, 22.41), (13.18, 22.88), (11.53, 22.76), (8.69, 21.94), (5.85, 19.92),
    (4.31, 19.81), (2.66, 19.1), (1.83, 18.27), (1.47, 17.44), (1, 15.67),
    (1, 13.54), (1.83, 11.29), (2.89, 10.34), (4.08, 10.11), (6.09, 10.23),
    (7.86, 11.05), (9.75, 12.95), (11.76, 12.71), (13.06, 13.06), (14.6, 14.01),
    (15.19, 14.01), (15.55, 13.66), (15.9, 12.59), (15.9, 11.29), (14.84, 7.86),
    (14.25, 7.27), (12.35, 7.15), (10.58, 6.44), (9.87, 6.09), (9.28, 5.26),
    (9.63, 3.13), (10.82, 2.06),
  ]

  func path(in rect: CGRect) -> Path {
    let scale = min(rect.width, rect.height) / 24
    var path = Path()
    path.addLines(
      Self.outline.map {
        CGPoint(x: rect.minX + $0.x * scale, y: rect.minY + $0.y * scale)
      })
    path.closeSubpath()
    return path
  }
}

extension Color {
  /// `defaultWorkoutAccent` in `lib/theme/tokens.dart`.
  fileprivate static let clock = Color(red: 1, green: 104 / 255, blue: 53 / 255)
  fileprivate static let quiet = Color(white: 0.62)
  fileprivate static let hairline = Color(white: 0.25)
  fileprivate static let outline = Color(red: 118 / 255, green: 118 / 255, blue: 130 / 255)
}

/// The app's own type, from the app's font files.
extension Font {
  fileprivate static func medium(_ size: CGFloat) -> Font {
    .custom("SpaceGrotesk-Medium", size: size, relativeTo: .headline)
  }

  fileprivate static func regular(_ size: CGFloat) -> Font {
    .custom("SpaceGrotesk-Regular", size: size, relativeTo: .subheadline)
  }
}
