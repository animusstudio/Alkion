import Flutter
import UIKit
import flutter_local_notifications

/// Brings the taps on +30s and Skip rest to `lib/session/rest_buttons.dart`,
/// one after the other. What a tap means is decided there alone.
///
/// The app's own Flutter takes a tap while it listens. iOS can also have
/// started the app for the tap only, with no screen and so without Flutter:
/// then an engine without a screen runs until no tap is left.
@MainActor
enum RestButtonTaps {
  private static var app: DartReceiver?
  private static var screenless: ScreenlessEngine?
  private static var last: Task<Void, Never>?
  private static var waiting = 0

  /// The app's own engine, before its Dart starts.
  static func register(engine: AnyObject, messenger: FlutterBinaryMessenger) {
    app = DartReceiver(engine: engine, messenger: messenger)
  }

  /// Returns when Dart has stored and shown the tap, as iOS can stop the app
  /// right after. The tap gets its ID and time here, once: given to a second
  /// engine because the first did not answer, it still counts once.
  static func deliver(_ button: String, payload: String) async {
    let tap: [String: Any] = [
      "id": UUID().uuidString.lowercased(),
      "tapped_at": Int64(Date().timeIntervalSince1970 * 1_000_000),
      "button": button,
      "payload": payload,
    ]
    let previous = last
    waiting += 1
    let turn = Task { @MainActor in
      await previous?.value
      await hand(over: tap)
      waiting -= 1
      if waiting == 0 { endScreenless() }
    }
    last = turn
    await turn.value
  }

  /// The limits of one tap together stay below the 30 seconds that iOS gives an
  /// intent. A tap that waits behind one that used them up can be lost.
  private static func hand(over tap: [String: Any]) async {
    // An app that is just opening gets a moment, instead of a second engine
    // beside it.
    if let app, await app.take(tap, start: 3, answer: 8) { return }
    guard let engine = screenless ?? ScreenlessEngine() else { return }
    screenless = engine
    if await !engine.receiver.take(tap, start: 8, answer: 8) { endScreenless() }
  }

  private static func endScreenless() {
    screenless?.end()
    screenless = nil
  }
}

/// The Dart side in one engine.
@MainActor
private final class DartReceiver {
  private let channel: FlutterMethodChannel
  /// Weak: the app's engine goes when iOS takes its screen away, and a channel
  /// to an engine that is gone never answers.
  private weak var engine: AnyObject?
  private var isListening = false

  init(engine: AnyObject, messenger: FlutterBinaryMessenger) {
    self.engine = engine
    channel = FlutterMethodChannel(
      name: "dev.animusstudio.alkion/rest-buttons", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      // Flutter calls on the main thread.
      MainActor.assumeIsolated {
        guard call.method == "listening" else {
          result(FlutterMethodNotImplemented)
          return
        }
        self?.isListening = true
        result(nil)
      }
    }
  }

  /// Whether Dart took the tap: it has [start] seconds to begin listening and
  /// then [answer] seconds.
  func take(_ tap: [String: Any], start: Int, answer: UInt64) async -> Bool {
    for _ in 0..<(start * 20) where !isListening && engine != nil {
      try? await Task.sleep(nanoseconds: 50_000_000)
    }
    guard isListening, engine != nil else { return false }
    return await withCheckedContinuation { continuation in
      let first = FirstAnswer(continuation)
      channel.invokeMethod("tap", arguments: tap) { reply in
        MainActor.assumeIsolated { first.give(reply is String) }
      }
      Task { @MainActor in
        try? await Task.sleep(nanoseconds: answer * 1_000_000_000)
        first.give(false)
      }
    }
  }
}

/// Dart's answer or the end of the wait, whichever comes first.
@MainActor
private final class FirstAnswer {
  private var continuation: CheckedContinuation<Bool, Never>?

  init(_ continuation: CheckedContinuation<Bool, Never>) {
    self.continuation = continuation
  }

  func give(_ taken: Bool) {
    continuation?.resume(returning: taken)
    continuation = nil
  }
}

/// Flutter without a screen, with only what `restButtonsMain` uses.
@MainActor
private final class ScreenlessEngine {
  let receiver: DartReceiver
  private let engine: FlutterEngine
  private let workoutActivity: IosWorkoutActivity

  init?() {
    let engine = FlutterEngine(name: "RestButtons", project: nil, allowHeadlessExecution: true)
    guard
      engine.run(
        withEntrypoint: "restButtonsMain",
        libraryURI: "package:alkion/session/rest_buttons.dart")
    else { return nil }
    // A channel needs a running engine. Dart itself starts on a later turn of
    // the main thread, so it finds all of them.
    self.engine = engine
    receiver = DartReceiver(engine: engine, messenger: engine.binaryMessenger)
    workoutActivity = IosWorkoutActivity(messenger: engine.binaryMessenger)
    IosSystem.register(messenger: engine.binaryMessenger)
    if let registrar = engine.registrar(forPlugin: "FlutterLocalNotificationsPlugin") {
      FlutterLocalNotificationsPlugin.register(with: RegistrarWithoutEvents(registrar))
    }
  }

  func end() {
    engine.destroyContext()
  }
}

/// Keeps the events of the app and of its screen from a second instance of a
/// plugin: iOS wants one answer to each alert, and the app's own instance gives
/// it.
private final class RegistrarWithoutEvents: NSObject, FlutterPluginRegistrar {
  private let registrar: FlutterPluginRegistrar

  init(_ registrar: FlutterPluginRegistrar) {
    self.registrar = registrar
  }

  func addApplicationDelegate(_ delegate: FlutterPlugin) {}
  func addSceneDelegate(_ delegate: FlutterSceneLifeCycleDelegate) {}

  var viewController: UIViewController? { registrar.viewController }
  func messenger() -> FlutterBinaryMessenger { registrar.messenger() }
  func textures() -> FlutterTextureRegistry { registrar.textures() }
  func register(_ factory: FlutterPlatformViewFactory, withId factoryId: String) {
    registrar.register(factory, withId: factoryId)
  }
  func register(
    _ factory: FlutterPlatformViewFactory, withId factoryId: String,
    gestureRecognizersBlockingPolicy policy: FlutterPlatformViewGestureRecognizersBlockingPolicy
  ) {
    registrar.register(factory, withId: factoryId, gestureRecognizersBlockingPolicy: policy)
  }
  func publish(_ value: NSObject) { registrar.publish(value) }
  func addMethodCallDelegate(_ delegate: FlutterPlugin, channel: FlutterMethodChannel) {
    registrar.addMethodCallDelegate(delegate, channel: channel)
  }
  func lookupKey(forAsset asset: String) -> String { registrar.lookupKey(forAsset: asset) }
  func lookupKey(forAsset asset: String, fromPackage package: String) -> String {
    registrar.lookupKey(forAsset: asset, fromPackage: package)
  }
  func valuePublished(byPlugin pluginKey: String) -> NSObject? {
    registrar.valuePublished(byPlugin: pluginKey)
  }
}
