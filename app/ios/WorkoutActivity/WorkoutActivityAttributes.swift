import ActivityKit
import Foundation

/// What the Live Activity shows. The app and the extension both compile this
/// file: iOS hands the values from one to the other by this type's name.
///
/// Every text comes from `lib/session/workout_activity.dart`, in the app's
/// language. Attributes and state together must stay below 4 KB; Dart keeps
/// them there.
@available(iOS 16.2, *)
struct WorkoutActivityAttributes: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    /// The workout's name.
    var name: String
    /// "Next · name", or nil when nothing is left to do.
    var next: String?
    var restStart: Date?
    var restEnd: Date?
    /// "Rest" and "Rest finished".
    var restLabel: String
    var restEndLabel: String
    /// The labels of the two buttons.
    var addRestLabel: String
    var skipRestLabel: String
    /// The opaque payload of `NotificationEnvelope` in Dart: what a button or a
    /// tap hands back. Swift never reads it.
    var action: String?

    /// The rest while it runs. After its end iOS draws the view once more with
    /// [isStale], as the state cannot change without the app.
    func rest(isStale: Bool) -> ClosedRange<Date>? {
      guard !isStale, let restStart, let restEnd, restStart < restEnd, restEnd > Date() else {
        return nil
      }
      return restStart...restEnd
    }

    /// The rest is over, but the app has not taken it away yet.
    func restIsOver(isStale: Bool) -> Bool {
      restEnd != nil && rest(isStale: isStale) == nil
    }
  }

  /// The start of the workout. It also tells one workout from another.
  var startedAt: Date

  /// iOS stores the values in between, so not to the last digit.
  func isSameWorkout(as other: WorkoutActivityAttributes) -> Bool {
    abs(startedAt.timeIntervalSince(other.startedAt)) < 1
  }
}
