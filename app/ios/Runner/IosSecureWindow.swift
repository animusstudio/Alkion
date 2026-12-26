import Flutter
import UIKit

/// The iOS side of `AnimusPlatformSecureWindow` in
/// `lib/ui/sync/animus_sign_in.dart`, with the channel and call of
/// `AlkionRuntime.kt`. iOS has no switch against screenshots: while secure is
/// on, a plain cover lies over the app whenever its scene is not active, so
/// the app switcher's picture shows the cover.
///
/// The scene is also inactive under a permission question or a system sheet;
/// the cover then stays until the app is active again. It is a view
/// in the app's own window and not a window of its own, so focus, keyboard and
/// rotation stay as they are. The keyboard is not covered: it does not show
/// what was typed, as the sign-in fields turn suggestions off.
@MainActor
final class IosSecureWindow: NSObject {
  /// `WorkoutTokens.bg` in `lib/theme/tokens.dart`.
  private static let background = UIColor { traits in
    traits.userInterfaceStyle == .dark
      ? UIColor(red: 0, green: 0, blue: 0, alpha: 1)
      : UIColor(red: 245 / 255, green: 246 / 255, blue: 248 / 255, alpha: 1)
  }

  private let channel: FlutterMethodChannel
  private var secure = false
  private var covers: [UIView] = []

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: "dev.animusstudio.alkion/secure-window", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self, call.method == "setSecure", let secure = call.arguments as? Bool else {
        result(FlutterMethodNotImplemented)
        return
      }
      self.setSecure(secure)
      result(nil)
    }
    let center = NotificationCenter.default
    center.addObserver(
      self, selector: #selector(sceneWillDeactivate(_:)),
      name: UIScene.willDeactivateNotification, object: nil)
    center.addObserver(
      self, selector: #selector(sceneDidActivate(_:)),
      name: UIScene.didActivateNotification, object: nil)
  }

  private func setSecure(_ secure: Bool) {
    self.secure = secure
    // Off leaves a cover that is up: behind it the password screen can still be
    // the last picture. The next activation takes it away.
    guard secure else { return }
    // The password can be asked for while the app is already behind.
    for case let scene as UIWindowScene in UIApplication.shared.connectedScenes
    where scene.activationState == .foregroundInactive || scene.activationState == .background {
      cover(scene)
    }
  }

  @objc private func sceneWillDeactivate(_ notification: Notification) {
    guard secure, let scene = notification.object as? UIWindowScene else { return }
    cover(scene)
  }

  /// The app has one scene, so its activation removes every cover, whether
  /// secure is still on or not.
  @objc private func sceneDidActivate(_ notification: Notification) {
    uncover()
  }

  private func cover(_ scene: UIWindowScene) {
    // The system's own windows, such as the keyboard's, have other levels.
    for window in scene.windows where window.windowLevel == .normal {
      if covers.contains(where: { $0.superview === window }) { continue }
      let cover = UIView(frame: window.bounds)
      cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      cover.backgroundColor = Self.background
      window.addSubview(cover)
      covers.append(cover)
    }
  }

  private func uncover() {
    covers.forEach { $0.removeFromSuperview() }
    covers.removeAll()
  }
}
