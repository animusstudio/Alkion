import Flutter
import UIKit
import UserNotifications

/// Small switches and answers of the iPhone, each with the channel and calls of
/// its Dart side: `lib/util/keep_screen_on.dart`, `lib/util/power_save.dart` and
/// `lib/session/ios_notifications.dart`. The mark that keeps the data out of the
/// iPhone's backup is set before Flutter starts; its channel only reads it.
@MainActor
enum IosSystem {
  static func register(messenger: FlutterBinaryMessenger) {
    answer("keep-screen-on", messenger) { call, result in
      if call.method == "setOn", let on = call.arguments as? Bool {
        UIApplication.shared.isIdleTimerDisabled = on
        result(nil)
      } else if call.method == "isOn" {
        result(UIApplication.shared.isIdleTimerDisabled)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    answer("power-save", messenger) { call, result in
      if call.method == "isOn" {
        result(ProcessInfo.processInfo.isLowPowerModeEnabled)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    answer("notifications", messenger) { call, result in
      switch call.method {
      case "notAskedYet":
        notAskedYet(result)
      case "saidNotNow":
        result(notNow.map { FileManager.default.fileExists(atPath: $0.path) } ?? false)
      case "rememberNotNow":
        result(
          notNow.map { FileManager.default.createFile(atPath: $0.path, contents: nil) } ?? false)
      case "removeDelivered":
        if let id = call.arguments as? Int {
          UNUserNotificationCenter.current().removeDeliveredNotifications(
            withIdentifiers: [String(id)])
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    answer("backup-exclusion", messenger) { call, result in
      if call.method == "isExcluded" {
        let values = try? dataFolder().resourceValues(forKeys: [.isExcludedFromBackupKey])
        result(values?.isExcludedFromBackup ?? false)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// Marks the folder that holds all of Alkion's data as not part of the
  /// iPhone's backup, as on Android: a copy on a second phone would share this
  /// installation's identity. The profiles, the notification journal, backups,
  /// exports and restores in progress all lie inside it, so what comes later is
  /// covered too. A failure never stops the app; the next start tries again.
  static func keepDataOutOfBackup() {
    do {
      var folder = try dataFolder()
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try folder.setResourceValues(values)
    } catch {
      NSLog("Alkion's data could not be kept out of the backup: %@", error.localizedDescription)
    }
  }

  private static func answer(
    _ name: String, _ messenger: FlutterBinaryMessenger,
    _ handler: @escaping FlutterMethodCallHandler
  ) {
    FlutterMethodChannel(name: "dev.animusstudio.alkion/\(name)", binaryMessenger: messenger)
      .setMethodCallHandler(handler)
  }

  /// `Library/Application Support`, what path_provider gives as the support
  /// folder.
  private static func dataFolder() throws -> URL {
    try FileManager.default.url(
      for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
  }

  /// "Not now" to the explanation, for this installation only: it lies beside the
  /// profile, so no backup of Alkion's holds it, and in the marked folder, so the
  /// iPhone's backup leaves it out too.
  private static var notNow: URL? {
    try? dataFolder().appendingPathComponent(
      ".\(Bundle.main.bundleIdentifier ?? "alkion")-notifications-not-now")
  }

  /// iOS answers on a thread of its own.
  private nonisolated static func notAskedYet(_ result: @escaping FlutterResult) {
    UNUserNotificationCenter.current().getNotificationSettings { settings in
      let notAsked = settings.authorizationStatus == .notDetermined
      DispatchQueue.main.async { result(notAsked) }
    }
  }
}
