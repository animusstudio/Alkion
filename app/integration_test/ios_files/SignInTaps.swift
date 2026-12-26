import XCTest

/// Real taps through signing in, on a simulator: `make -C app
/// sign-in-ios-simulator` and `browser-sign-in-ios-simulator`, which install the
/// app and start the servers (integration_test/ios_simulator.py): SERVER is the
/// address, SERVER_USER and SERVER_PASSWORD are made up for the run.
final class SignInTaps: Taps {
  /// From Profile with name and password, in the app; the workout goes up. Then
  /// the app is closed and opened, and is still signed in.
  @MainActor func testSignIn() throws {
    let user = try given("SERVER_USER")
    let password = try given("SERVER_PASSWORD")
    launch()
    try openProfile(at: server)
    try tap(server, "No server in Profile") { field("Server address").exists }
    try enterAddress()
    try tap(button("Continue anyway"), "Continue anyway", patience: 30) {
      field("Username").exists || problem.exists
    }
    XCTAssertFalse(problem.exists, "the app shows an error before the name and password")
    try enter(user, into: "Username")
    try enter(password, into: "Password")
    keep("1-name-and-password")
    try tap(button("Sign in"), "Sign in", patience: 60) { connected.exists || problem.exists }
    XCTAssertFalse(problem.exists, "signing in shows an error")
    keep("2-connected")
    try tap(button("Done"), "Done after signing in") { isReady(server) }
    try waitForSync()
    keep("3-synced")

    app.terminate()
    launch()
    try openProfile(at: server)
    try waitForSync()
    // "Last synced" is still that of before. The button takes no tap while a sync
    // runs, so it comes back once the server has answered the kept sign-in.
    let syncNow = button("Sync now")
    try wait("Sync now, to take a tap") { isReady(syncNow) }
    syncNow.tap()
    try wait("the end of another sync") { isReady(syncNow) }
    let stopped = text("Sync is paused").exists || text("Could not sync").exists
    XCTAssertFalse(stopped, "the sign-in no longer works after opening again")
    try waitForSync()
    keep("4-still-signed-in")
  }

  /// From the first screen, in the system's own sign-in window: closed once, then
  /// its page's link is tapped. The workout comes down.
  @MainActor func testBrowser() throws {
    launch()
    try tap(button("Sign in"), "Sign in on the first screen") {
      field("Server address").exists
    }
    try enterAddress()
    let warning = button("Continue anyway")
    try tap(warning, "Continue anyway") { !warning.exists }

    // Closed with its own button: no error, and it opens again.
    var window = try waitForWindow()
    keep("1-sign-in-window")
    let again = row("Sign in with the browser")
    try closeWindow(window) { isReady(again) || problem.exists }
    XCTAssertFalse(problem.exists, "closing the window shows an error")
    keep("2-window-closed")

    try tap(again, "Sign in with the browser") { !again.exists }
    window = try waitForWindow()
    try tap(link(in: window), "the link of the page", patience: 30) {
      connected.exists || problem.exists
    }
    XCTAssertFalse(problem.exists, "signing in shows an error")
    try wait("the window to go") { isReady(button("Done")) }
    keep("3-connected")
    try tap(button("Done"), "Done after signing in", patience: 90) {
      isReady(button("History"))
    }
    try findWorkoutInHistory()
    keep("4-workout-in-history")
  }

  private func given(_ name: String) throws -> String {
    try XCTUnwrap(ProcessInfo.processInfo.environment[name], "TEST_RUNNER_\(name) is not set")
  }

  // MARK: The app

  /// The one row of the Server group in Profile, before and after signing in.
  @MainActor private var server: XCUIElement {
    app.buttons.matching(
      NSPredicate(
        format: "label BEGINSWITH 'No server' OR label BEGINSWITH 'Alkion reference server'")
    ).firstMatch
  }

  @MainActor private var connected: XCUIElement { text("This phone is connected to") }

  /// Every failed sign-in ends with this button, or with the address again.
  @MainActor private var problem: XCUIElement {
    app.descendants(matching: .any).matching(
      NSPredicate(
        format: "label == 'Try again' OR label CONTAINS %@ OR label CONTAINS %@",
        "reach the server", "an Alkion server")
    ).firstMatch
  }

  /// Signed in, and nothing left to send.
  @MainActor private func waitForSync() throws {
    let signedIn = app.buttons.matching(
      NSPredicate(
        format: "label BEGINSWITH 'Alkion reference server' AND label CONTAINS 'Connected'")
    ).firstMatch
    try wait("the server in Profile, connected") { signedIn.exists }
    try wait("the end of the sync") { text("Last synced").exists }
  }

  /// The address, and the page that says it is plain HTTP.
  @MainActor private func enterAddress() throws {
    try enter(try given("SERVER"), into: "Server address")
    try tap(button("Continue"), "Continue", patience: 30) {
      button("Continue anyway").exists || problem.exists
    }
    XCTAssertFalse(problem.exists, "the app does not accept the server's address")
  }

  /// Any type: which one the system gives a Flutter text field is its own matter.
  @MainActor private func field(_ label: String) -> XCUIElement {
    app.descendants(matching: .any).matching(
      NSPredicate(format: "label == %@", label)
    ).firstMatch
  }

  @MainActor private func enter(_ text: String, into label: String) throws {
    let target = field(label)
    for _ in 0..<3 {
      try wait("the field \(label), to take a tap") { isReady(target) }
      target.tap()
      if poll(10, { app.keyboards.firstMatch.exists }) { break }
    }
    // With a keyboard there already, nothing shows when this field has it.
    _ = poll(2) { false }
    app.typeText(text)
  }

  // MARK: The system's sign-in window

  @MainActor private func link(in window: XCUIApplication) -> XCUIElement {
    window.descendants(matching: .any).matching(
      NSPredicate(format: "label == %@", "Sign in as Sam")
    ).firstMatch
  }

  /// The application whose elements the window's are: the app itself, as for the
  /// file dialogs, or else the process that draws it. That one comes second,
  /// because asking for it where it does not answer ends the test.
  @MainActor private func waitForWindow() throws -> XCUIApplication {
    if poll(60, { isReady(link(in: app)) }) { return app }
    let safari = XCUIApplication(bundleIdentifier: "com.apple.SafariViewService")
    if safari.state == .runningForeground || safari.state == .runningBackground {
      if poll(15, { isReady(link(in: safari)) }) { return safari }
    }
    throw NotShown(what: "the page in the sign-in window")
  }

  /// The app's own page under the window has a Cancel too, still among the
  /// elements but covered. It would lead back to the address, not to the method.
  @MainActor private func closeWindow(
    _ window: XCUIApplication, until done: () -> Bool
  ) throws {
    let buttons = window.buttons.matching(
      NSPredicate(format: "label ==[c] 'Cancel' OR label ==[c] 'Close'"))
    for _ in 0..<4 {
      var own: XCUIElement?
      try wait("the window's own Cancel") {
        own = firstReady(buttons.allElementsBoundByIndex)
        return own != nil || done()
      }
      if done() { return }
      own?.tap()
      if poll(10, done) { return }
    }
    throw NotShown(what: "the app after closing the sign-in window")
  }

  // MARK: What the system may ask

  @MainActor private lazy var springboard = XCUIApplication(
    bundleIdentifier: "com.apple.springboard")
  private var lastLook = Date.distantPast

  /// The system may ask whether the app may use the site to sign in, and whether
  /// to save the password. Both are optional: a private window need not ask.
  @MainActor override func clearTheWay() {
    // Every look takes a while; one in two seconds is enough.
    if Date().timeIntervalSince(lastLook) < 2 { return }
    lastLook = Date()
    let mayUse = springboard.alerts.buttons.matching(
      NSPredicate(format: "label == 'Continue'")
    ).firstMatch
    let notNow = NSPredicate(format: "label == 'Not Now'")
    let answers = [
      mayUse,
      app.buttons.matching(notNow).firstMatch,
      springboard.buttons.matching(notNow).firstMatch,
    ]
    firstReady(answers)?.tap()
  }
}
