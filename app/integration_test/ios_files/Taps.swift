import XCTest

/// What every test here shares: the installed development app, finding, tapping
/// and waiting, and what a failure leaves. It has no test of its own.
///
/// Flutter widgets are found by their spoken labels, the English texts of
/// lib/l10n/app_en.arb. The folder OUTPUT gets, for each picture, the elements
/// on that screen.
class Taps: XCTestCase {
  @MainActor lazy var app = XCUIApplication(
    bundleIdentifier: "dev.animusstudio.alkion.dev")
  var output = URL(fileURLWithPath: "/")
  /// The files of a failure are there. Only the first one leaves any.
  var failed = false

  override func setUpWithError() throws {
    continueAfterFailure = false
    let folder = try XCTUnwrap(
      ProcessInfo.processInfo.environment["OUTPUT"], "TEST_RUNNER_OUTPUT is not set")
    output = URL(fileURLWithPath: folder, isDirectory: true)
  }

  // MARK: The app

  @MainActor func launch() {
    app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
    app.launch()
  }

  /// The one workout of app_flow.dart: a single exercise, Bench press.
  @MainActor func findWorkoutInHistory() throws {
    let history = button("History")
    try tap(history, "the History tab") { isSelected(history) }
    let workout = app.buttons.matching(
      NSPredicate(format: "label CONTAINS %@", "1\u{00A0}exercise")
    ).firstMatch
    try wait("the workout in History") { workout.exists }
    try tap(workout, "the workout in History") { text("Bench press").exists }
  }

  /// Profile, scrolled until [entry] can take a tap.
  @MainActor func openProfile(at entry: XCUIElement) throws {
    let profile = button("Profile")
    try tap(profile, "the Profile tab") { isSelected(profile) }
    for _ in 0..<10 where !(isReady(entry) && entry.frame.maxY < profile.frame.minY) {
      app.swipeUp(velocity: .slow)
    }
  }

  // MARK: Finding, tapping, waiting

  @MainActor func button(_ label: String) -> XCUIElement {
    app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
  }

  /// A row of a list, found by the start of its spoken label: its title. The
  /// label goes on with the other lines of the row.
  @MainActor func row(_ title: String) -> XCUIElement {
    app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
  }

  /// Anything whose label holds [part]: Flutter may join texts into one label.
  @MainActor func text(_ part: String) -> XCUIElement {
    app.descendants(matching: .any).matching(
      NSPredicate(format: "label CONTAINS %@", part)
    ).firstMatch
  }

  /// Any type: which one the system gives a Flutter text field is its own matter.
  @MainActor func field(_ label: String) -> XCUIElement {
    app.descendants(matching: .any).matching(
      NSPredicate(format: "label == %@", label)
    ).firstMatch
  }

  @MainActor func enter(_ text: String, into label: String) throws {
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

  @MainActor func isReady(_ element: XCUIElement) -> Bool {
    element.exists && element.isEnabled && element.isHittable
  }

  /// XCTest ends the test when it is asked this about something not there yet, as
  /// a tab while the app still loads.
  @MainActor func isSelected(_ element: XCUIElement) -> Bool {
    element.exists && element.isSelected
  }

  @MainActor func firstReady(_ elements: [XCUIElement]) -> XCUIElement? {
    elements.first { isReady($0) }
  }

  /// Taps until [done]: a tap is lost while a screen or a dialog still moves.
  /// A button that already took one is disabled or covered, so it gets no other.
  @MainActor func tap(
    _ element: XCUIElement, _ name: String, patience: TimeInterval = 10,
    until done: () -> Bool
  ) throws {
    for _ in 0..<4 {
      try wait("\(name), to take a tap") { done() || isReady(element) }
      if done() { return }
      element.tap()
      if poll(patience, done) { return }
    }
    throw NotShown(what: "what follows \(name)")
  }

  @MainActor func wait(_ name: String, until condition: () -> Bool) throws {
    if !poll(60, condition) { throw NotShown(what: name) }
  }

  /// Runs again and again while a test waits: a subclass answers here what the
  /// system may put over the app, or may not.
  @MainActor func clearTheWay() {}

  @MainActor func poll(_ seconds: TimeInterval, _ condition: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while !condition() {
      if Date() > end { return false }
      clearTheWay()
      RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    }
    return true
  }

  struct NotShown: Error, CustomStringConvertible {
    let what: String
    var description: String { "Not shown in time: \(what)" }
  }

  // MARK: What a machine nobody can look at leaves

  @MainActor func keep(_ name: String) {
    let file = output.appendingPathComponent(name)
    try? XCUIScreen.main.screenshot().pngRepresentation
      .write(to: file.appendingPathExtension("png"))
    try? app.debugDescription.write(
      to: file.appendingPathExtension("txt"), atomically: true, encoding: .utf8)
  }

  @MainActor func keepFailure() {
    keep("at-the-failure")
    // An alert of the system itself is in this tree.
    try? XCUIApplication(bundleIdentifier: "com.apple.springboard").debugDescription
      .write(
        to: output.appendingPathComponent("at-the-failure-system.txt"),
        atomically: true, encoding: .utf8)
  }

  /// Every failure comes through here, also one of XCTest's own.
  override func record(_ issue: XCTIssue) {
    if !failed && Thread.isMainThread {
      failed = true
      MainActor.assumeIsolated { keepFailure() }
    }
    super.record(issue)
  }
}
