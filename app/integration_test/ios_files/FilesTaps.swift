import XCTest

/// Real taps through the installed development app and the system's own file
/// dialogs, on a simulator: `make -C app save-ios-backup` and
/// `restore-ios-backup`, which install the app (integration_test/ios_simulator.py).
///
/// Flutter widgets are found by their spoken labels, the English texts of
/// lib/l10n/app_en.arb. The dialogs run in a process of their own, but their
/// elements are in the app's own tree; asking for that process as an app fails.
/// The folder OUTPUT gets, for each picture, the elements on that screen.
final class FilesTaps: XCTestCase {
  @MainActor private lazy var app = XCUIApplication(
    bundleIdentifier: "dev.animusstudio.alkion.dev")
  private var output = URL(fileURLWithPath: "/")
  private var failed = false

  override func setUpWithError() throws {
    continueAfterFailure = false
    let folder = try XCTUnwrap(
      ProcessInfo.processInfo.environment["OUTPUT"], "TEST_RUNNER_OUTPUT is not set")
    output = URL(fileURLWithPath: folder, isDirectory: true)
  }

  /// The workout the flow program left, and a backup of it on the iPhone.
  @MainActor func testSave() throws {
    launch()
    try findWorkoutInHistory()

    let profile = button("Profile")
    try tap(profile, "the Profile tab") { profile.isSelected }
    // Its spoken label also has the second line, the last backup.
    let entry = app.buttons.matching(
      NSPredicate(format: "label BEGINSWITH %@", "Backup & restore")
    ).firstMatch
    for _ in 0..<10 where !(isReady(entry) && entry.frame.maxY < profile.frame.minY) {
      app.swipeUp(velocity: .slow)
    }
    let create = button("Back up now")
    try tap(entry, "Backup & restore in Profile") { isReady(create) }

    // Cancelled once: a plain notice, and the dialog opens again.
    let refused = text("Couldn't complete")
    try tap(create, "Back up now", patience: 60) { dialog.exists }
    try settleDialog()
    keep("1-save-dialog")
    XCTAssertFalse(refused.exists, "an error behind the open dialog")
    // Only its first page, the list of places, has the button.
    if !cancel.exists { try tap(back, "back to the list of places") { cancel.exists } }
    try tap(cancel, "Cancel in the save dialog") { text("Save cancelled").exists }
    XCTAssertFalse(refused.exists, "cancelling shows an error")
    try tap(button("OK"), "OK after cancelling") { !text("Save cancelled").exists }

    try tap(create, "Back up now, again", patience: 60) { dialog.exists }
    try openOnMyIPhone()
    keep("2-save-on-my-iphone")
    let saved = text("Copy saved and checked")
    try tap(button("Save"), "Save in the save dialog") { saved.exists || refused.exists }
    XCTAssertFalse(refused.exists, "the backup was not saved")
    keep("3-saved")

    // The app shortens a long name, but not before the end of the unique part.
    let notice = text("alkion-backup-").label
    let name = try XCTUnwrap(
      notice.range(of: "alkion-backup-[0-9A-Za-z-]+", options: .regularExpression)
        .map { String(notice[$0]) }, "no file name in: \(notice)")
    try name.write(
      to: output.appendingPathComponent("backup.txt"), atomically: true, encoding: .utf8)
  }

  /// That backup, chosen on the first screen of a new installation.
  @MainActor func testRestore() throws {
    let name = try String(
      contentsOf: output.appendingPathComponent("backup.txt"), encoding: .utf8)
    launch()
    let restore = button("Restore a backup")

    // Swiped away once: the same screen, and the dialog opens again.
    try tap(restore, "Restore a backup") { dialog.exists }
    try settleDialog()
    keep("4-open-dialog")
    dialog.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).press(
      forDuration: 0.1,
      thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
    try wait("the first screen after swiping the dialog away") {
      !dialog.exists && isReady(restore)
    }
    XCTAssertTrue(button("Start on this phone").exists, "cancelling left the first screen")
    XCTAssertFalse(
      text("Your data and the backup are kept").exists, "cancelling shows an error")

    try tap(restore, "Restore a backup, again") { dialog.exists }
    try openOnMyIPhone()
    keep("5-open-on-my-iphone")
    let question = text("Restore this backup on this device?")
    let file = NSPredicate(format: "label CONTAINS %@", name)
    try tap(app.cells.matching(file).firstMatch, "the file \(name)") { question.exists }
    try tap(button("Restore"), "Restore in the question", patience: 90) {
      isReady(button("History"))
    }
    try findWorkoutInHistory()
    keep("6-restored")
  }

  // MARK: The app

  @MainActor private func launch() {
    app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
    app.launch()
  }

  /// The one workout of app_flow.dart: a single exercise, Bench press.
  @MainActor private func findWorkoutInHistory() throws {
    let history = button("History")
    try tap(history, "the History tab") { history.isSelected }
    let workout = app.buttons.matching(
      NSPredicate(format: "label CONTAINS %@", "1\u{00A0}exercise")
    ).firstMatch
    try wait("the workout in History") { workout.exists }
    try tap(workout, "the workout in History") { text("Bench press").exists }
  }

  // MARK: The system's dialogs

  /// The dialog's own bar; Flutter draws no such element.
  @MainActor private var dialog: XCUIElement { app.navigationBars.firstMatch }

  @MainActor private var back: XCUIElement { app.buttons["BackButton"].firstMatch }

  /// It opens on the list of places and goes on to one by itself, seconds
  /// later: wait until its pages have stayed the same for a while.
  @MainActor private func settleDialog() throws {
    var seen: [Bool] = []
    var since = Date()
    try wait("the dialog to settle") {
      let now = [dialog.exists, back.exists, cancel.exists]
      if now != seen {
        seen = now
        since = Date()
      }
      return now[0] && (now[1] || now[2]) && Date().timeIntervalSince(since) > 4
    }
  }

  @MainActor private var cancel: XCUIElement {
    app.buttons.matching(
      NSPredicate(format: "label ==[c] 'Cancel' OR label ==[c] 'Close'")
    ).firstMatch
  }

  /// A dialog opens where the last one was, on Recents or in the list of places.
  @MainActor private func openOnMyIPhone() throws {
    try settleDialog()
    let place = "On My iPhone"
    let named = NSPredicate(format: "label == %@", place)
    let title = app.navigationBars.descendants(matching: .any).matching(named).firstMatch
    let rows = [
      app.cells.matching(
        NSPredicate(format: "label BEGINSWITH %@ OR identifier CONTAINS %@", place, place)
      ).firstMatch,
      app.staticTexts.matching(named).firstMatch,
    ]
    let browse = button("Browse")
    for _ in 0..<4 {
      // A cold machine takes long to fill the first dialog.
      try wait("\(place) or Browse in the dialog") {
        title.exists || firstReady(rows) != nil || isReady(browse)
      }
      if title.exists { return }
      if let row = firstReady(rows) {
        row.tap()
        if poll(10, { title.exists || firstReady(rows) == nil }) { return }
      } else {
        browse.tap()
        _ = poll(5) { title.exists || firstReady(rows) != nil }
      }
    }
    throw NotShown(what: "\(place) in the dialog")
  }

  // MARK: Finding, tapping, waiting

  @MainActor private func button(_ label: String) -> XCUIElement {
    app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
  }

  /// Anything whose label holds [part]: Flutter may join texts into one label.
  @MainActor private func text(_ part: String) -> XCUIElement {
    app.descendants(matching: .any).matching(
      NSPredicate(format: "label CONTAINS %@", part)
    ).firstMatch
  }

  @MainActor private func isReady(_ element: XCUIElement) -> Bool {
    element.exists && element.isEnabled && element.isHittable
  }

  @MainActor private func firstReady(_ elements: [XCUIElement]) -> XCUIElement? {
    elements.first { isReady($0) }
  }

  /// Taps until [done]: a tap is lost while a screen or a dialog still moves.
  /// A button that already took one is disabled or covered, so it gets no other.
  @MainActor private func tap(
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

  @MainActor private func wait(_ name: String, until condition: () -> Bool) throws {
    if !poll(60, condition) { throw NotShown(what: name) }
  }

  @MainActor private func poll(_ seconds: TimeInterval, _ condition: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while !condition() {
      if Date() > end { return false }
      RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    }
    return true
  }

  private struct NotShown: Error, CustomStringConvertible {
    let what: String
    var description: String { "Not shown in time: \(what)" }
  }

  // MARK: What a machine nobody can look at leaves

  @MainActor private func keep(_ name: String) {
    let file = output.appendingPathComponent(name)
    try? XCUIScreen.main.screenshot().pngRepresentation
      .write(to: file.appendingPathExtension("png"))
    try? app.debugDescription.write(
      to: file.appendingPathExtension("txt"), atomically: true, encoding: .utf8)
  }

  /// Every failure comes through here, also one of XCTest's own.
  override func record(_ issue: XCTIssue) {
    if !failed && Thread.isMainThread {
      failed = true
      MainActor.assumeIsolated {
        keep("at-the-failure")
        // An alert of the system itself is in this tree.
        try? XCUIApplication(bundleIdentifier: "com.apple.springboard").debugDescription
          .write(
            to: output.appendingPathComponent("at-the-failure-system.txt"),
            atomically: true, encoding: .utf8)
      }
    }
    super.record(issue)
  }
}
