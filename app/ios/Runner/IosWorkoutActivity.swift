import ActivityKit
import Flutter
import UIKit
import WidgetKit

/// The iOS side of `lib/session/workout_activity.dart`: the running workout as
/// a Live Activity, on the lock screen and in the Dynamic Island. Older iOS and
/// Live Activities that are switched off only get another answer, never an
/// error.
///
/// iOS keeps the Live Activity when the app ends, so nothing about it is kept
/// here: each call asks iOS what is there.
final class IosWorkoutActivity: NSObject, FlutterSceneLifeCycleDelegate {
  private let channel: FlutterMethodChannel
  /// The Live Activity was tapped and Dart has not asked for it yet.
  private var opened = false

  /// Without a screen there is no tap to hear of (`IosRestButtons.swift`).
  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: "dev.animusstudio.alkion/workout-activity", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterMethodNotImplemented)
        return
      }
      self.handle(call, result)
    }
  }

  convenience init(registrar: FlutterPluginRegistrar) {
    self.init(messenger: registrar.messenger())
    registrar.addSceneDelegate(self)
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    guard #available(iOS 16.2, *) else {
      switch call.method {
      case "show": result("unsupported")
      case "state": result(["supported": false])
      case "end", "takeOpened": result(nil)
      default: result(FlutterMethodNotImplemented)
      }
      return
    }
    // Flutter calls on the main thread.
    MainActor.assumeIsolated {
      switch call.method {
      case "show":
        guard let request = WorkoutActivityRequest(call.arguments) else {
          result(FlutterError(code: "arguments", message: nil, details: nil))
          return
        }
        WorkoutActivities.inTurn { result(await WorkoutActivities.show(request)) }
      case "end":
        WorkoutActivities.inTurn {
          await WorkoutActivities.end()
          result(nil)
        }
      case "state":
        WorkoutActivities.inTurn { result(WorkoutActivities.report()) }
      case "takeOpened":
        let opened = self.opened
        self.opened = false
        if opened {
          result(["payload": orNull(WorkoutActivities.action)])
        } else {
          result(nil)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  // A tap opens the app with an activity of this type, as the views name no
  // address. It can come before Dart runs, so it waits here until Dart asks.

  func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions?
  ) -> Bool {
    MainActor.assumeIsolated {
      connectionOptions?.userActivities.contains { takeTap($0) } ?? false
    }
  }

  func scene(_ scene: UIScene, continue userActivity: NSUserActivity) -> Bool {
    takeTap(userActivity)
  }

  private func takeTap(_ activity: NSUserActivity) -> Bool {
    guard #available(iOS 16.2, *), activity.activityType == NSUserActivityTypeLiveActivity else {
      return false
    }
    opened = true
    channel.invokeMethod("opened", arguments: nil)
    return true
  }

  func sceneDidBecomeActive(_ scene: UIScene) {
    guard #available(iOS 16.2, *) else { return }
    MainActor.assumeIsolated {
      WorkoutActivities.inTurn { await WorkoutActivities.showWaiting() }
    }
  }
}

/// The arguments of `show`. Times are milliseconds since 1970.
@available(iOS 16.2, *)
private struct WorkoutActivityRequest {
  let attributes: WorkoutActivityAttributes
  let state: WorkoutActivityAttributes.ContentState

  init?(_ arguments: Any?) {
    guard let values = arguments as? [String: Any],
      let startedAt = Self.date(values["started_at"]),
      let name = values["name"] as? String,
      let restLabel = values["rest_label"] as? String,
      let restEndLabel = values["rest_end_label"] as? String,
      let addRestLabel = values["add_rest_label"] as? String,
      let skipRestLabel = values["skip_rest_label"] as? String
    else { return nil }
    attributes = WorkoutActivityAttributes(startedAt: startedAt)
    state = WorkoutActivityAttributes.ContentState(
      name: name, next: values["next"] as? String,
      restStart: Self.date(values["rest_start"]), restEnd: Self.date(values["rest_end"]),
      restLabel: restLabel, restEndLabel: restEndLabel,
      addRestLabel: addRestLabel, skipRestLabel: skipRestLabel,
      action: values["action"] as? String)
  }

  private static func date(_ value: Any?) -> Date? {
    (value as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
  }
}

/// The app's Live Activities, of which there is at most one.
@available(iOS 16.2, *)
@MainActor
private enum WorkoutActivities {
  private typealias WorkoutActivity = Activity<WorkoutActivityAttributes>

  private static var last: Task<Void, Never>?
  /// iOS starts a Live Activity only while the app is in front. One asked for
  /// at another time starts when the app is back.
  private static var waiting: WorkoutActivityRequest?
  /// Why the last start failed, for [report].
  private static var failure: String?

  /// Runs [work] after everything before it, so that calls close together end
  /// in the order they came.
  static func inTurn(_ work: @escaping @MainActor () async -> Void) {
    let previous = last
    last = Task { @MainActor in
      await previous?.value
      await work()
    }
  }

  /// The payload in the running Live Activity.
  static var action: String? {
    WorkoutActivity.activities.first { isRunning($0) }?.content.state.action
  }

  /// Changes the running Live Activity or starts one, and ends all others:
  /// those of another workout, or left by an app that was ended.
  static func show(_ request: WorkoutActivityRequest) async -> String {
    waiting = nil
    guard ActivityAuthorizationInfo().areActivitiesEnabled else { return "off" }
    var running: WorkoutActivity?
    for activity in WorkoutActivity.activities {
      if running == nil, isRunning(activity),
        activity.attributes.isSameWorkout(as: request.attributes)
      {
        running = activity
      } else {
        await activity.end(nil, dismissalPolicy: .immediate)
      }
    }
    // At this moment iOS draws the view again and says that it is out of date.
    let staleDate = request.state.restEnd.flatMap { $0 > Date() ? $0 : nil }
    let content = ActivityContent(state: request.state, staleDate: staleDate)
    if let running {
      if running.content.state != request.state || running.activityState == .stale {
        await running.update(content)
      }
      return "shown"
    }
    guard UIApplication.shared.applicationState != .background else {
      waiting = request
      return "waiting"
    }
    do {
      _ = try WorkoutActivity.request(
        attributes: request.attributes, content: content, pushType: nil)
      failure = nil
      return "shown"
    } catch ActivityAuthorizationError.visibility {
      waiting = request
      return "waiting"
    } catch {
      failure = String(describing: error)
      return "failed"
    }
  }

  static func showWaiting() async {
    guard let request = waiting else { return }
    _ = await show(request)
  }

  static func end() async {
    waiting = nil
    for activity in WorkoutActivity.activities {
      await activity.end(nil, dismissalPolicy: .immediate)
    }
  }

  /// What iOS holds, for the check on the simulator.
  static func report() -> [String: Any] {
    [
      "supported": true,
      "enabled": ActivityAuthorizationInfo().areActivitiesEnabled,
      "waiting": waiting != nil,
      "failure": orNull(failure),
      "activities": WorkoutActivity.activities.map { activity in
        let state = activity.content.state
        return [
          "id": activity.id,
          "state": String(describing: activity.activityState),
          "started_at": milliseconds(activity.attributes.startedAt),
          "name": state.name,
          "next": orNull(state.next),
          "rest_start": milliseconds(state.restStart),
          "rest_end": milliseconds(state.restEnd),
          "stale_at": milliseconds(activity.content.staleDate),
          "action": orNull(state.action),
        ] as [String: Any]
      },
    ]
  }

  private static func isRunning(_ activity: WorkoutActivity) -> Bool {
    activity.activityState == .active || activity.activityState == .stale
  }

  private static func milliseconds(_ date: Date?) -> Any {
    orNull(date.map { Int64(($0.timeIntervalSince1970 * 1000).rounded()) })
  }
}

/// Flutter's channel takes no nil inside a map.
private func orNull(_ value: Any?) -> Any {
  value ?? NSNull()
}
