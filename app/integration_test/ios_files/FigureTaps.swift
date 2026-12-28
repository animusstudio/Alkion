import UIKit
import XCTest

/// Explore's body figure under a real finger. app_flow.dart gives its touches to
/// Flutter itself, so it would not notice a native view that keeps them.
extension Taps {
  @MainActor func touchFigure() throws {
    let plan = button("Plan")
    try tap(plan, "the Plan tab") { isSelected(plan) }
    let explore = button("Explore muscles")
    try tap(button("Exercises"), "Exercises in Plan") { explore.exists }
    let front = button("Front")
    try tap(explore, "Explore muscles") { front.exists }

    // These buttons come with the drawn figure and lie in its lower corner.
    let zoom = button("Zoom in")
    var place = CGRect.zero
    try wait("the figure in Explore, at rest") {
      guard isReady(zoom) else { return false }
      let before = place
      place = zoom.frame
      return place == before
    }
    let screen = app.frame
    let top = front.frame.maxY + 8
    let area = CGRect(
      x: 16, y: top, width: screen.width - 32, height: zoom.frame.maxY + 4 - top)

    // The figure stands in the middle; app_flow.dart has the same point.
    let chest = CGPoint(x: area.midX + 0.04 * area.height, y: top + 0.23 * area.height)
    let selected = button("Show exercises · Chest")
    for _ in 0..<4 where !selected.exists {
      point(chest).tap()
      _ = poll(5) { selected.exists }
    }
    if !selected.exists { throw NotShown(what: "Chest, after taps on the figure's chest") }
    keep("5-figure-tapped")

    // The view the app is turned to is not spoken, so the pixels tell. Nothing
    // else moves in this part of the screen.
    var still = pixels(in: area)
    var since = Date()
    try wait("the figure to hold still") {
      let now = pixels(in: area)
      if now != still {
        still = now
        since = Date()
      }
      return now != nil && Date().timeIntervalSince(since) > 2
    }
    // From between the legs: there a tap instead of a drag selects nothing.
    let start = CGPoint(x: area.midX, y: area.midY)
    point(start).press(
      forDuration: 0.1, thenDragTo: point(CGPoint(x: start.x - 120, y: start.y)))
    try wait("the figure, turned by a drag") {
      let now = pixels(in: area)
      return now != nil && now != still
    }
    XCTAssertTrue(selected.exists, "the drag chose another muscle")
    keep("6-figure-turned")
  }

  @MainActor private func point(_ place: CGPoint) -> XCUICoordinate {
    app.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: place.x, dy: place.y))
  }

  @MainActor private func pixels(in area: CGRect) -> Data? {
    guard let image = XCUIScreen.main.screenshot().image.cgImage else { return nil }
    let scale = CGFloat(image.width) / app.frame.width
    let part = CGRect(
      x: area.minX * scale, y: area.minY * scale,
      width: area.width * scale, height: area.height * scale)
    return image.cropping(to: part).flatMap { UIImage(cgImage: $0).pngData() }
  }
}
