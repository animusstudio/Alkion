import XCTest

/// Real taps through the installed development app and the system's own file
/// dialogs, on a simulator: `make -C app save-ios-backup` and
/// `restore-ios-backup`, which install the app (integration_test/ios_simulator.py).
///
/// The dialogs run in a process of their own, but their elements are in the
/// app's own tree; asking for that process as an app fails.
final class FilesTaps: Taps {
  /// The workout the flow program left, and a backup of it on the iPhone.
  @MainActor func testSave() throws {
    launch()
    try findWorkoutInHistory()

    // Its spoken label also has the second line, the last backup.
    let entry = row("Backup & restore")
    try openProfile(at: entry)
    let create = button("Back up now")
    try tap(entry, "Backup & restore in Profile") { isReady(create) }

    // Cancelled once: a plain notice, and the dialog opens again.
    let refused = text("Couldn't complete")
    try tap(create, "Back up now", patience: 60) { dialog.exists }
    try settleDialog()
    keep("1-save-dialog")
    XCTAssertFalse(refused.exists, "an error behind the open dialog")
    try cancelDialog { text("Save cancelled").exists }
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

  /// Only its first page, the list of places, has the button. A slow machine can
  /// still go on to a place just before the tap: then back, and again.
  @MainActor private func cancelDialog(until done: () -> Bool) throws {
    for _ in 0..<6 {
      try wait("Cancel in the save dialog, or the way back to it") {
        done() || isReady(cancel) || isReady(back)
      }
      if done() { return }
      if isReady(cancel) {
        cancel.tap()
        if poll(10, done) { return }
      } else if isReady(back) {
        back.tap()
        _ = poll(5) { isReady(cancel) }
      }
    }
    throw NotShown(what: "what follows Cancel in the save dialog")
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
}
