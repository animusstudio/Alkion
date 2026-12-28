import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var documents: IosDocuments?
  private var secureWindow: IosSecureWindow?
  private var workoutActivity: IosWorkoutActivity?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Before anything writes data.
    IosSystem.keepDataOutOfBackup()
    // The notification package hears of a shown or tapped alert through this.
    UNUserNotificationCenter.current().delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    IosSystem.register(messenger: engineBridge.applicationRegistrar.messenger())
    documents = IosDocuments(messenger: engineBridge.applicationRegistrar.messenger())
    secureWindow = IosSecureWindow(messenger: engineBridge.applicationRegistrar.messenger())
    engineBridge.applicationRegistrar.register(
      IosCharacterBodyFactory(messenger: engineBridge.applicationRegistrar.messenger()),
      withId: IosCharacterBodyFactory.viewType)
    // Only a plugin's registrar passes on the scene's events.
    workoutActivity = engineBridge.pluginRegistry.registrar(forPlugin: "IosWorkoutActivity")
      .map { IosWorkoutActivity(registrar: $0) }
    RestButtonTaps.register(
      engine: engineBridge.pluginRegistry,
      messenger: engineBridge.applicationRegistrar.messenger())
  }
}
