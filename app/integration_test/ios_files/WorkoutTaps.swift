import XCTest

/// Real taps through a workout as iOS shows it outside the app, on a simulator:
/// `make -C app workout-ios-simulator`, which installs the app afresh
/// (integration_test/ios_simulator.py), because iOS asks about notifications
/// once per installation.
///
/// The Dynamic Island, the lock screen's list and the alert belong to the home
/// screen's program, `springboard`. The list is Notification Center here: Apple
/// has no public call that locks the simulator, and both show the same.
///
/// The test has numbered parts. One that breaks names itself in its failure,
/// leaves its own files, and lets the next ones run. What only Apple decides,
/// such as whether the clock can be read, goes to notes.txt instead.
final class WorkoutTaps: Taps {
  @MainActor private lazy var springboard = XCUIApplication(
    bundleIdentifier: "com.apple.springboard")
  private var part = "0"
  private var broken: Set<String> = []

  /// The rest as last read or made: when it ends, and the end it had before +30s.
  private var rest: Rest?
  private var endBefore: Date?
  /// Whether the elements of the list stay when it closes; then only its title
  /// tells the alert, and the small Dynamic Island may say the same.
  private var listLingers = false
  /// The latest end of a rest that was skipped, or finished with its workout.
  private var lastEnd = Date.distantPast

  /// What the Live Activity and the alert say; the open Dynamic Island too.
  private let next = "Next · Bench press"
  private let more = "+30s"
  private let skip = "Skip rest"

  private struct Rest {
    let left, total: TimeInterval
    let end: Date
  }

  override func setUpWithError() throws {
    try super.setUpWithError()
    continueAfterFailure = true
  }

  @MainActor func testWorkout() throws {
    step("1-question", answerTheQuestion)
    mayAllow = true
    // Without a rest there is nothing to see in the other parts.
    guard step("2-rest", startRest) else { return }
    step("3-island", openTheIsland)
    step("4-list", readTheList)
    step("5-more", addThirtySeconds)
    step("6-alert", waitForTheAlert)
    step("7-ended-more", addThirtySecondsAfterTheEnd)
    step("8-ended-skip", skipAfterTheEnd)
    step("9-finish", finishTheWorkout)
  }

  // MARK: The parts

  /// The explanation comes first, then iOS' own question.
  @MainActor private func answerTheQuestion() throws {
    launch()
    let start = button("Start empty")
    try tap(button("Start on this phone"), "Start on this phone", patience: 60) {
      isReady(start)
    }
    let goOn = button("Continue")
    let allow = springboard.buttons.matching(
      NSPredicate(format: "label == 'Allow'")
    ).firstMatch
    try tap(start, "Start empty on Today", patience: 30) { goOn.exists }
    XCTAssertFalse(allow.exists, "iOS asks before the explanation")
    keep("1-explanation")
    try tap(goOn, "Continue in the explanation", patience: 30) { allow.exists }
    keep("1-question")
    try tap(allow, "Allow in the question of iOS") { !allow.exists }
    try wait("the workout after the question") { isReady(button("Add exercise")) }
  }

  /// Three sets of bench press, so that there is a next one after two of them.
  @MainActor private func startRest() throws {
    let search = "Search exercises or muscle…"
    try tap(button("Add exercise"), "Add exercise", patience: 30) { field(search).exists }
    try enter("bench press", into: search)
    try tap(row("Bench press,"), "Bench press in the list", patience: 30) { logSet.exists }
    try addSet()
    try addSet()
    try haveRest(150)
    keep("2-rest")
  }

  @MainActor private func openTheIsland() throws {
    try goHome()
    if !poll(10, { system("Rest").exists }) {
      note("The elements do not name the small Dynamic Island.")
    }
    // The app still shrinks into it.
    _ = poll(2) { false }
    keep("3-island")
    // Its place, on every iPhone that has one.
    let island = springboard.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: springboard.frame.width / 2, dy: 32))
    let open = system(next)
    for seconds in [1.0, 1.5, 2, 3] where !open.exists {
      if app.state == .runningForeground { try goHome() }
      island.press(forDuration: seconds)
      _ = poll(6) { open.exists }
    }
    // It closes by itself after a while, so all is asked before the picture.
    let opened = open.exists
    let buttons = [more, skip].filter { system($0).exists }
    keep("3-island-open")
    if !opened { throw NotShown(what: "the open Dynamic Island with the next exercise") }
    XCTAssertEqual(buttons, [more, skip], "the buttons in the open Dynamic Island")
  }

  @MainActor private func readTheList() throws {
    try openList()
    // Time for a question of iOS, which comes with the first Live Activity.
    _ = poll(5) { false }
    keep("4-list")
    let seen = words(of: springboard)
    let wanted = [
      ("the workout's name", "\\bCustom\\b"), ("Rest", "\\bRest\\b(?! finished)"),
      ("the next exercise", next), (more, "\\+30s"), (skip, skip),
    ]
    let missing = wanted.filter { _, pattern in
      !seen.contains { $0.range(of: pattern, options: .regularExpression) != nil }
    }
    XCTAssertEqual(missing.map { $0.0 }, [], "not in the list")
  }

  /// In the background: 30 seconds more, and Alkion does not come forward.
  @MainActor private func addThirtySeconds() throws {
    if left < 45 { try haveRest(100) }
    guard let before = rest else { throw NotShown(what: "a rest") }
    if app.state == .runningForeground || !system(more).exists { try openList() }
    try waitUntilDrawn(before)
    let clockBefore = clock()
    try press(more)
    rest = Rest(left: before.left + 30, total: before.total + 30, end: before.end + 30)
    endBefore = before.end
    expectBehind()
    noteClock(before: clockBefore)
    keep("5-more")
  }

  /// The time tells whether +30s moved it. On the home screen only the alert
  /// says what comes next: the small Dynamic Island has no room for it.
  @MainActor private func waitForTheAlert() throws {
    guard let end = rest?.end else { throw NotShown(what: "a rest") }
    try goHome()
    listLingers = !poll(20) { !system(next).exists }
    if listLingers { note("The closed list keeps its elements: see the picture of the alert.") }
    if let endBefore, Date() > endBefore {
      note("Too late to see whether an alert came at the old time.")
    }
    let shown = poll(end.timeIntervalSinceNow + 25) { alertShows }
    let late = Date().timeIntervalSince(end)
    keep("6-alert")
    if !shown { throw NotShown(what: "the alert Rest finished, until 25 seconds after its time") }
    note("The alert was seen \(Int(late.rounded())) seconds after the end of the rest.")
    let old = endBefore.map { ", the old time was \(Int($0.timeIntervalSince(end))) s" } ?? ""
    XCTAssert((-8...20).contains(late), "the alert came at \(Int(late)) s\(old)")
    // For the eye: whether the Live Activity itself says so can be late.
    try openList()
    keep("6-list-after-the-rest")
  }

  /// The same with the app's process ended: the tap counts exactly once, and a
  /// tap on the Live Activity opens the workout.
  @MainActor private func addThirtySecondsAfterTheEnd() throws {
    let before = try haveRest(130)
    try endTheProcess(during: before)
    let clockBefore = clock()
    try press(more)
    expectBehind()
    // iOS starts the app without a screen for it. Only the clock shows when it
    // is done, and maybe not to a test, so it gets a time of its own.
    _ = poll(20) { false }
    noteClock(before: clockBefore)
    keep("7-ended-more")
    try openFromTheList()
    var after: Rest?
    try wait("the rest in the workout, opened from the list") {
      after = readRest()
      return after != nil
    }
    keep("7-opened")
    guard let after else { return }
    rest = after
    XCTAssertEqual(after.total, before.total + 30, "the length of the rest, in seconds")
    XCTAssertEqual(
      after.end.timeIntervalSince(before.end), 30, accuracy: 6, "the end of the rest moved by")
  }

  @MainActor private func skipAfterTheEnd() throws {
    let before = try haveRest(130)
    try endTheProcess(during: before)
    try press(skip)
    lastEnd = before.end
    try wait("the Live Activity without a rest") { !system(skip).exists }
    XCTAssertLessThan(Date(), before.end, "the rest ran out, so this proves nothing")
    XCTAssertTrue(system(next).exists, "the Live Activity went away with the rest")
    expectBehind()
    keep("8-ended-skip")
    try openFromTheList()
    try wait("the workout, opened from the list") { isReady(minimize) }
    XCTAssertFalse(poll(5) { readRest() != nil }, "the skipped rest runs again")
    keep("8-opened")
  }

  /// With a rest running, so that its planned alert has to go too.
  @MainActor private func finishTheWorkout() throws {
    try showWorkout()
    let finish = button("Finish workout")
    for _ in 0..<6 {
      try wait("Log set or Finish workout") { isReady(finish) || isReady(logSet) }
      if isReady(finish) { break }
      let label = logSet.label
      try tap(logSet, label, patience: 30) {
        finish.exists || (logSet.exists && logSet.label != label)
      }
    }
    if let running = readRest() {
      lastEnd = max(lastEnd, running.end)
    } else {
      note("No rest ran when the workout was finished.")
    }
    try tap(finish, "Finish workout", patience: 60) { text("DURATION").exists }
    try goHome()
    _ = poll(3) { false }
    keep("9-finished")
    // An alert planned for a rest that is gone would come until then.
    XCTAssertFalse(
      poll(lastEnd.timeIntervalSinceNow + 10) { alertShows },
      "an alert for a rest that was skipped or finished")

    for attempt in 0..<4 {
      pullDown(attempt)
      if poll(5, { !iconsShow }) { break }
    }
    if iconsShow { throw NotShown(what: "the list, with nothing of Alkion in it") }
    _ = poll(3) { false }
    keep("9-list-empty")
    let left = words(of: springboard).filter { word in
      [next, skip, "Rest finished", "Custom,"].contains { word.contains($0) }
    }
    XCTAssertEqual(left, [], "still in the list after Finish")
  }

  // MARK: The workout in the app

  @MainActor private var logSet: XCUIElement { row("Log set") }
  @MainActor private var minimize: XCUIElement { button("Minimize") }

  private var left: TimeInterval { rest?.end.timeIntervalSinceNow ?? 0 }

  @MainActor private func addSet() throws {
    let add = button("Add set")
    try tap(button("Exercise options"), "Exercise options") { isReady(add) }
    try tap(add, "Add set") { !add.exists }
  }

  @MainActor private func showWorkout() throws {
    app.activate()
    let resume = button("Resume workout")
    try wait("the open workout") {
      if isReady(resume) { resume.tap() }
      return isReady(minimize)
    }
  }

  /// Alkion in front, with a rest that has [seconds] left. Its own buttons make
  /// it: a set is logged if no rest runs, and +30s as often as needed. So no part
  /// depends on how long the one before it took.
  @MainActor @discardableResult private func haveRest(_ seconds: TimeInterval) throws -> Rest {
    try showWorkout()
    if readRest() == nil {
      if !logSet.exists { try addSet() }
      try tap(logSet, "Log set", patience: 30) { readRest() != nil }
    }
    let longer = button(more)
    for _ in 0..<8 {
      guard let now = readRest() else { break }
      if now.left >= seconds {
        // The Live Activity and the alert follow a moment later.
        _ = poll(3) { false }
        rest = now
        endBefore = nil
        return now
      }
      if isReady(longer) { longer.tap() }
      _ = poll(10) { readRest().map { $0.total != now.total } ?? false }
    }
    throw NotShown(what: "a rest with \(Int(seconds)) seconds left")
  }

  /// The rest under the workout's title, spoken as "1:12 / 1:30".
  @MainActor private func readRest() -> Rest? {
    for word in words(of: app) {
      guard let found = word.wholeMatch(of: #/(\d+):(\d\d) / (\d+):(\d\d)/#),
        let minutes = Double(found.1), let seconds = Double(found.2),
        let totalMinutes = Double(found.3), let totalSeconds = Double(found.4)
      else { continue }
      let left = minutes * 60 + seconds
      return Rest(
        left: left, total: totalMinutes * 60 + totalSeconds,
        end: Date().addingTimeInterval(left))
    }
    return nil
  }

  /// As iOS does to free memory: to an app in the background, whose Live Activity
  /// stays. Ended in front right after a change, it left iOS drawing that change
  /// for more than ten seconds. Leaves the list open.
  @MainActor private func endTheProcess(during rest: Rest) throws {
    try openList()
    try waitUntilDrawn(rest)
    app.terminate()
    try wait("the end of Alkion's process") { app.state == .notRunning }
    if iconsShow || !system(more).exists { try openList() }
    try waitUntilDrawn(rest)
  }

  /// Until iOS has drawn a change, the list shows the old time under a spinner,
  /// and a tap on a button there opens the app instead.
  @MainActor private func waitUntilDrawn(_ rest: Rest) throws {
    guard poll(5, { shownLeft() != nil }) else {
      note("The list does not say the time, so nothing tells whether it is up to date.")
      return
    }
    let start = Date()
    let isDrawn = poll(40) {
      shownLeft().map { abs($0 - rest.end.timeIntervalSinceNow) < 10 } ?? false
    }
    let waited = Int(Date().timeIntervalSince(start).rounded())
    if !isDrawn {
      throw NotShown(what: "the rest as it is now; the list says \(clock() ?? "nothing")")
    }
    if waited > 2 { note("iOS drew the change \(waited) seconds after the list was open.") }
  }

  @MainActor private func expectBehind() {
    XCTAssertFalse(
      poll(5) { app.state == .runningForeground }, "the button brought Alkion forward")
  }

  // MARK: The home screen and what iOS shows over it

  @MainActor private func goHome() throws {
    XCUIDevice.shared.press(.home)
    try wait("the home screen") { app.state != .runningForeground }
  }

  /// Anything of the system's whose label holds [part].
  @MainActor private func system(_ part: String) -> XCUIElement {
    springboard.descendants(matching: .any).matching(
      NSPredicate(format: "label CONTAINS %@", part)
    ).firstMatch
  }

  @MainActor private var alertShows: Bool {
    (listLingers || system(next).exists) && system("Rest finished").exists
  }

  /// Safari is in the dock of a new simulator. Under the list it takes no tap.
  @MainActor private var iconsShow: Bool {
    isReady(springboard.icons.matching(NSPredicate(format: "label == 'Safari'")).firstMatch)
  }

  @MainActor private func openList() throws {
    try goHome()
    // An open Dynamic Island or an alert says the same until it is gone.
    _ = poll(10) { !system(next).exists }
    let iconsBefore = iconsShow
    for attempt in 0..<4 {
      pullDown(attempt)
      if poll(8, { system(next).exists }) {
        if !iconsBefore || iconsShow {
          note("The icons do not tell whether the list is open: \(iconsBefore), \(iconsShow).")
        }
        return
      }
    }
    throw NotShown(what: "the Live Activity in the list")
  }

  /// From the top edge, left of the Dynamic Island. Where exactly a finger has to
  /// start is Apple's matter, so every attempt starts elsewhere.
  @MainActor private func pullDown(_ attempt: Int) {
    let starts = [(0.15, 0.0), (0.15, 0.01), (0.3, 0.0), (0.05, 0.005)]
    let (x, y) = starts[attempt % starts.count]
    springboard.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).press(
      forDuration: 0.1,
      thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.85)))
  }

  /// Once: a second tap would count too.
  @MainActor private func press(_ label: String) throws {
    let holds = NSPredicate(format: "label CONTAINS %@", label)
    let named = springboard.buttons.matching(holds).firstMatch
    try wait("\(label) outside the app") { named.exists || system(label).exists }
    tapMiddle(of: named.exists ? named : system(label))
  }

  /// On the headline: a button of a Live Activity also takes a tap on the line
  /// right above it.
  @MainActor private func openFromTheList() throws {
    for _ in 0..<3 {
      if app.state != .runningForeground, system(next).exists {
        system(next).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
          .withOffset(CGVector(dx: 0, dy: -35)).tap()
      }
      if poll(20, { app.state == .runningForeground }) { return }
    }
    throw NotShown(what: "Alkion after a tap on the Live Activity")
  }

  /// Also where iOS does not say that something can be tapped.
  @MainActor private func tapMiddle(of element: XCUIElement) {
    element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
  }

  /// The words with the clock in them, if the Live Activity's elements say it.
  @MainActor private func clock() -> String? {
    words(of: springboard).first { word in
      word.contains("Rest") && word.contains(#/\d:\d\d|\d+ (?:second|minute)/#)
    }
  }

  /// The seconds left of the rest, as the list says them.
  @MainActor private func shownLeft() -> TimeInterval? {
    guard let found = clock()?.firstMatch(of: #/(\d+):(\d\d)/#),
      let minutes = Double(found.1), let seconds = Double(found.2)
    else { return nil }
    return minutes * 60 + seconds
  }

  @MainActor private func noteClock(before: String?) {
    note("The clock said \(before ?? "nothing") before +30s, \(clock() ?? "nothing") after.")
  }

  /// Every label and value on the screen of [application].
  @MainActor private func words(of application: XCUIApplication) -> [String] {
    // Asked about an app that is not there, XCTest may report a failure.
    guard application !== app || app.state == .runningForeground,
      let screen = try? application.snapshot()
    else { return [] }
    var words: [String] = []
    var open: [any XCUIElementSnapshot] = [screen]
    while let element = open.popLast() {
      words.append(element.label)
      if let value = element.value as? String { words.append(value) }
      open.append(contentsOf: element.children)
    }
    return words.filter { !$0.isEmpty }
  }

  // MARK: What the system may ask

  private var mayAllow = false
  private var lastLook = Date.distantPast

  /// iOS asks in its list whether Alkion may go on showing Live Activities.
  @MainActor override func clearTheWay() {
    // Every look takes a while; one in two seconds is enough.
    if !mayAllow || Date().timeIntervalSince(lastLook) < 2 { return }
    lastLook = Date()
    let answers = ["Always Allow", "Allow"].map { label in
      springboard.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
    }
    guard let answer = firstReady(answers) else { return }
    note("iOS asked something; the answer was \(answer.label).")
    keep("ios-asks-\(part)")
    answer.tap()
  }

  // MARK: Parts, and what they leave

  @MainActor @discardableResult private func step(
    _ name: String, _ body: @MainActor () throws -> Void
  ) -> Bool {
    part = name
    failed = false
    do {
      try body()
    } catch {
      XCTFail("\(error)")
    }
    note(broken.contains(name) ? "broken" : "passed")
    return !broken.contains(name)
  }

  override func record(_ issue: XCTIssue) {
    broken.insert(part)
    var issue = issue
    issue.compactDescription = "Part \(part): \(issue.compactDescription)"
    super.record(issue)
  }

  @MainActor override func keepFailure() { keep("at-the-failure-\(part)") }

  /// The app's elements only while it is in front: behind, it may not answer.
  @MainActor override func keep(_ name: String) {
    if app.state == .runningForeground {
      super.keep(name)
    } else {
      try? XCUIScreen.main.screenshot().pngRepresentation
        .write(to: output.appendingPathComponent("\(name).png"))
    }
    try? springboard.debugDescription.write(
      to: output.appendingPathComponent("\(name)-system.txt"),
      atomically: true, encoding: .utf8)
  }

  private func note(_ text: String) {
    let line = "\(part): \(text)\n"
    print(line, terminator: "")
    let file = output.appendingPathComponent("notes.txt")
    let before = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
    try? (before + line).write(to: file, atomically: true, encoding: .utf8)
  }
}
