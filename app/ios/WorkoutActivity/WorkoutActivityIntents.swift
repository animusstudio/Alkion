import AppIntents

// The two buttons of a running rest on the Live Activity, from iOS 17 on. The
// app and the extension both compile this file: the views name the intents, and
// iOS runs them in the app, which it starts in the background if it has to.
// `RestButtonTaps` is `ios/Runner/IosRestButtons.swift` there.
//
// iOS never shows them anywhere else. The labels people see come with the state.

@available(iOS 17.0, *)
struct AddRestIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "+30s"
  static let isDiscoverable = false
  static let openAppWhenRun = false
  static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

  /// `state.action` as it was when the button was drawn.
  @Parameter(title: "Payload")
  var payload: String

  init() {}

  init(payload: String) {
    self.payload = payload
  }

  func perform() async throws -> some IntentResult {
    await RestButtonTaps.deliver("add", payload: payload)
    return .result()
  }
}

@available(iOS 17.0, *)
struct SkipRestIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Skip rest"
  static let isDiscoverable = false
  static let openAppWhenRun = false
  static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

  /// `state.action` as it was when the button was drawn.
  @Parameter(title: "Payload")
  var payload: String

  init() {}

  init(payload: String) {
    self.payload = payload
  }

  func perform() async throws -> some IntentResult {
    await RestButtonTaps.deliver("skip", payload: payload)
    return .result()
  }
}
