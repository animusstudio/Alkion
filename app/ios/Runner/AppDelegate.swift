import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var documents: IosDocuments?
  private var secureWindow: IosSecureWindow?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    documents = IosDocuments(messenger: engineBridge.applicationRegistrar.messenger())
    secureWindow = IosSecureWindow(messenger: engineBridge.applicationRegistrar.messenger())
    engineBridge.applicationRegistrar.register(
      IosCharacterBodyFactory(messenger: engineBridge.applicationRegistrar.messenger()),
      withId: IosCharacterBodyFactory.viewType)
  }
}
