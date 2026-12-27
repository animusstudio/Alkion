import Flutter
import UIKit
import WebKit
import os

/// The iOS side of `lib/ui/character_body.dart`, with the view type, channels,
/// messages and limits of `CharacterBodyView.kt` and `BodyPickGuard.java`: the
/// page in `assets/character_body/` draws the figure in a web view that can
/// load nothing but the files listed here.
/// `test/ui/character_body_hosts_test.dart` compares both sides.
final class IosCharacterBodyFactory: NSObject, FlutterPlatformViewFactory {
  static let viewType = "dev.animusstudio.alkion/character-body"

  private let messenger: FlutterBinaryMessenger
  private let files = BodyFile.all()

  init(messenger: FlutterBinaryMessenger) {
    self.messenger = messenger
    super.init()
  }

  func create(
    withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?
  ) -> FlutterPlatformView {
    let channel = FlutterMethodChannel(
      name: "\(Self.viewType)/\(viewId)", binaryMessenger: messenger)
    let files = self.files
    // Flutter creates its views on the main thread.
    let surface = MainActor.assumeIsolated {
      BodySurface(frame: frame, channel: channel, files: files)
    }
    let web: UIView = MainActor.assumeIsolated { surface.web }
    return IosCharacterBody(surface: surface, web: web)
  }
}

/// What Flutter holds. It has no call for the end of a view: it lets go of it.
private final class IosCharacterBody: NSObject, FlutterPlatformView {
  private let surface: BodySurface
  private let web: UIView

  init(surface: BodySurface, web: UIView) {
    self.surface = surface
    self.web = web
    super.init()
  }

  func view() -> UIView { web }

  deinit {
    let surface = self.surface
    DispatchQueue.main.async { surface.close() }
  }
}

private let bodyScheme = "alkion-body"
private let bodyHost = "figure"
private let bodyOrigin = "\(bodyScheme)://\(bodyHost)/"

/// One figure on screen: a page of its own that ends with it.
@MainActor
private final class BodySurface: NSObject {
  private static let maxMessage = 1024
  private static let pickLimit = 1.5
  private static let messageName = "alkionBody"

  /// The bridge name the page expects, and `Object.hasOwn` for iOS 15.0 to
  /// 15.3. The page's content rules do not apply to the app's own scripts.
  private static let bridge = """
    if (!Object.hasOwn) {
      Object.defineProperty(Object, 'hasOwn', {
        value: (object, key) => Object.prototype.hasOwnProperty.call(object, key),
        configurable: true, writable: true,
      });
    }
    Object.defineProperty(window, 'AlkionNative', {
      value: Object.freeze({
        postMessage: text => window.webkit.messageHandlers.\(messageName).postMessage(text),
      }),
    });
    """

  /// The whole state each time, so a late one never brings back an older one.
  /// The reset is what lets a page that started unseen load once it is seen;
  /// the page ignores it from the second time on. WebKit calls the page loaded
  /// before its modules have run, so the first state waits for them, 10 s of the
  /// page's own time at most.
  private static let update = """
    for (let turn = 0; !window.AlkionBody && turn < 200; turn++) {
      await new Promise(resolve => setTimeout(resolve, 50));
    }
    const body = window.AlkionBody;
    if (!body) return false;
    body.hostPaused(paused);
    body.reset(1);
    if (display) body.update(display);
    if (pick) body.pick(pick);
    return true;
    """

  @MainActor
  private final class Pick {
    init(_ request: BodyPick, _ result: @escaping FlutterResult) {
      self.request = request
      self.result = result
    }

    let request: BodyPick
    let result: FlutterResult
  }

  let web: WKWebView

  private let channel: FlutterMethodChannel
  private let server: BodyFileServer
  /// Counts the loads of the page, so that nothing late from one that ended
  /// is taken for the next one's.
  private var page = 0
  private var navigation: WKNavigation?
  private var opened = false
  private var loaded = false
  /// iOS ended the page's process while nobody saw it; the page is loaded
  /// again when the app is back in front.
  private var ended = false
  /// The page was loaded again in front of the person and is not ready yet.
  private var reopened = false
  /// Broken for good: a retry in Dart makes a new view.
  private var failed = false
  private var closed = false
  private var paused: Bool
  private var display: BodyDisplay?
  private var rendered: BodyFrame?
  private var pick: Pick?
  /// At most one script runs in the page. What changes meanwhile goes out as
  /// one newest state.
  private var evaluating = false
  private var waiting = false

  init(frame: CGRect, channel: FlutterMethodChannel, files: [String: BodyFile]) {
    self.channel = channel
    server = BodyFileServer(files)
    paused = UIApplication.shared.applicationState == .background
    let messages = BodyMessages()
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    configuration.setURLSchemeHandler(server, forURLScheme: bodyScheme)
    configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
    configuration.preferences.isTextInteractionEnabled = false
    configuration.mediaTypesRequiringUserActionForPlayback = .all
    configuration.userContentController.add(messages, name: Self.messageName)
    configuration.userContentController.addUserScript(
      WKUserScript(source: Self.bridge, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    web = WKWebView(frame: frame, configuration: configuration)
    super.init()
    messages.surface = self
    web.navigationDelegate = self
    // Always see-through: Flutter paints what the figure sits on.
    web.isOpaque = false
    web.backgroundColor = .clear
    web.underPageBackgroundColor = .clear
    web.scrollView.backgroundColor = .clear
    web.scrollView.isScrollEnabled = false
    web.scrollView.bounces = false
    web.scrollView.contentInsetAdjustmentBehavior = .never
    web.allowsLinkPreview = false
    // Flutter handles every touch and says what the figure shows.
    web.isUserInteractionEnabled = false
    web.accessibilityElementsHidden = true
    #if DEBUG
      if #available(iOS 16.4, *) { web.isInspectable = true }
    #endif
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterError(code: "disposed", message: "Body surface disposed", details: nil))
        return
      }
      self.handle(call, result)
    }
    let center = NotificationCenter.default
    center.addObserver(
      self, selector: #selector(didEnterBackground),
      name: UIApplication.didEnterBackgroundNotification, object: nil)
    center.addObserver(
      self, selector: #selector(willEnterForeground),
      name: UIApplication.willEnterForegroundNotification, object: nil)
    open()
  }

  private func open() {
    guard let index = URL(string: bodyOrigin + "index.html") else { return }
    page += 1
    ended = false
    opened = false
    loaded = false
    evaluating = false
    navigation = web.load(URLRequest(url: index))
  }

  func close() {
    guard !closed else { return }
    closed = true
    invalidatePick()
    display = nil
    channel.setMethodCallHandler(nil)
    NotificationCenter.default.removeObserver(self)
    web.navigationDelegate = nil
    web.stopLoading()
    server.forgetTasks()
    web.configuration.userContentController.removeAllUserScripts()
    web.configuration.userContentController.removeScriptMessageHandler(
      forName: Self.messageName)
  }

  @objc private func didEnterBackground() { setPaused(true) }
  @objc private func willEnterForeground() { setPaused(false) }

  private func setPaused(_ value: Bool) {
    guard value != paused else { return }
    paused = value
    invalidatePick()
    if ended, !paused { open() }
    send()
  }

  private func cancelPick() {
    let pick = self.pick
    self.pick = nil
    pick?.result(nil)
  }

  private func invalidatePick() {
    rendered = nil
    cancelPick()
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    guard !closed, !failed else {
      result(FlutterError(code: "disposed", message: "Body surface disposed", details: nil))
      return
    }
    switch call.method {
    case "pick":
      guard let request = BodyPick(call.arguments) else {
        result(FlutterError(code: "invalid_pick", message: "Invalid body pick", details: nil))
        return
      }
      start(request, result)
    case "display":
      guard let next = BodyDisplay(call.arguments) else {
        result(
          FlutterError(
            code: "invalid_display", message: "Invalid body display state", details: nil))
        return
      }
      if display?.message != next.message { invalidatePick() }
      display = next
      send()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func start(_ request: BodyPick, _ result: @escaping FlutterResult) {
    cancelPick()
    guard !paused, loaded, let display, display.visible, display.paused, display.picking,
      request.frame == rendered
    else {
      result(nil)
      return
    }
    let pick = Pick(request, result)
    self.pick = pick
    send()
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.pickLimit) { [weak self] in
      guard let self, self.pick === pick else { return }
      self.cancelPick()
    }
  }

  private func send() {
    waiting = true
    drain()
  }

  private func drain() {
    guard !closed, !failed, loaded, waiting, !evaluating else { return }
    waiting = false
    evaluating = true
    let page = self.page
    var state: [String: Any] = ["paused": paused, "display": NSNull(), "pick": NSNull()]
    if let display { state["display"] = display.message }
    if let pick { state["pick"] = pick.request.message }
    // The method behind Swift's `callAsyncJavaScript`. That one is in a library
    // that some iOS 18 simulators lack, and the app then does not start.
    web.__callAsyncJavaScript(Self.update, arguments: state, inFrame: nil, in: .page) {
      [weak self] value, error in
      guard let self, !self.closed, !self.failed, page == self.page else { return }
      self.evaluating = false
      // No page to talk to: one of its scripts is missing or broken. Any other
      // error comes from the end of the process, which is reported on its own.
      if value as? Bool == false || (error as? WKError)?.code == .javaScriptExceptionOccurred {
        self.fail()
        return
      }
      self.drain()
    }
  }

  private func fail() {
    guard !closed, !failed else { return }
    failed = true
    invalidatePick()
    web.isHidden = true
    channel.invokeMethod(
      "status", arguments: ["version": bodyProtocol, "status": "error", "yaw": 0.0])
    bodyLog.error("The page of the figure failed")
  }

  /// iOS ends the process of a page to free memory, mostly in the background.
  /// The figure comes back by itself, but a page that ends again before it was
  /// ready does so in front of the person only once.
  private func processEnded() {
    guard !closed, !failed else { return }
    bodyLog.error("The process of the figure's page ended")
    let seen = !paused && display?.visible == true
    guard !seen || !reopened else {
      fail()
      return
    }
    invalidatePick()
    server.forgetTasks()
    page += 1
    loaded = false
    evaluating = false
    channel.invokeMethod(
      "status", arguments: ["version": bodyProtocol, "status": "loading", "yaw": 0.0])
    if paused {
      ended = true
    } else {
      reopened = seen
      open()
    }
  }

  /// A load that the end of the process cut off is not a failure.
  private func loadFailed(_ navigation: WKNavigation?, _ error: Error) {
    guard !loaded, !ended, navigation === self.navigation,
      (error as? URLError)?.code != .cancelled,
      (error as? WKError)?.code != .webContentProcessTerminated
    else { return }
    fail()
  }

  /// A message of the page, held to the same limits as on Android.
  fileprivate func receive(_ message: WKScriptMessage) {
    let origin = message.frameInfo.securityOrigin
    guard !closed, !failed, message.frameInfo.isMainFrame, origin.`protocol` == bodyScheme,
      origin.host == bodyHost, let text = message.body as? String,
      text.utf16.count <= Self.maxMessage,
      let event = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
      bodyInteger(event["version"]) == bodyProtocol
    else { return }
    if event["type"] as? String == "pick" {
      receivePick(event)
    } else {
      receiveStatus(event)
    }
  }

  private func receivePick(_ event: [String: Any]) {
    guard Set(event.keys) == BodyPick.keys.union(["type", "region", "lease"]),
      let answer = BodyPick(event.filter { BodyPick.keys.contains($0.key) }),
      let pick, !paused, answer.id == pick.request.id, answer.frame == pick.request.frame,
      answer.frame == rendered
    else { return }
    var safe = answer.frame.message
    safe["id"] = answer.id
    if let region = event["region"] as? String, bodyRegions.contains(region) {
      safe["region"] = region
    } else if event["region"] is NSNull {
      safe["region"] = NSNull()
    } else {
      return
    }
    self.pick = nil
    pick.result(safe)
  }

  private func receiveStatus(_ event: [String: Any]) {
    guard let status = event["status"] as? String,
      ["loading", "ready", "unavailable", "error"].contains(status),
      let yaw = bodyAngle(event["yaw"])
    else { return }
    var safe: [String: Any] = ["version": bodyProtocol, "status": status, "yaw": yaw]
    // Whether the intro turn is running; Dart spends a figure's intro on it.
    if bodyFlag(event["intro"]) == true { safe["intro"] = true }
    if let command = bodyInteger(event["command"]), let turn = bodyAngle(event["turn"]),
      let revision = bodyInteger(event["revision"])
    {
      safe["command"] = command
      safe["turn"] = turn
      safe["revision"] = revision
    }
    let frame = BodyFrame(event)
    if let frame { safe.merge(frame.message) { $1 } }
    if status == "ready" { reopened = false }
    if status == "ready", let frame, frame.generation == display?.generation {
      rendered = frame
    } else if status != "ready" {
      invalidatePick()
    }
    channel.invokeMethod("status", arguments: safe)
    #if DEBUG
      logStatus(status, event)
    #endif
  }

  #if DEBUG
    /// Totals and times of the drawing, and after a failure what the page has.
    private func logStatus(_ status: String, _ event: [String: Any]) {
      let times = [
        "frames", "loadMs", "manifestMs", "binaryMs", "maskMs", "hashMs", "fontMs", "rendererMs",
        "firstFrameMs", "iP50", "iP90", "dP50", "dP90",
      ].compactMap { key in bodyNumber(event[key]).map { "\(key)=\($0)" } }
      bodyLog.log("\(status, privacy: .public) \(times.joined(separator: " "), privacy: .public)")
      guard status == "error" || status == "unavailable" else { return }
      let probe = """
        const has = kind => !!document.createElement('canvas').getContext(kind);
        return JSON.stringify({
          secure: isSecureContext, digest: !!(window.crypto && crypto.subtle),
          webgl: has('webgl'), webgl2: has('webgl2'), hidden: document.hidden,
          width: innerWidth, height: innerHeight,
          fonts: Array.from(document.fonts, font => font.status),
        });
        """
      web.__callAsyncJavaScript(probe, arguments: [:], inFrame: nil, in: .page) { value, _ in
        bodyLog.error("The page has \(value as? String ?? "no answer", privacy: .public)")
      }
    }
  #endif
}

extension BodySurface: WKNavigationDelegate {
  /// Only the page itself, once a load: no link, no other window, no reload. The
  /// name for Objective-C turns a signature that does not fit into a build error.
  @objc(webView:decidePolicyForNavigationAction:decisionHandler:)
  func webView(
    _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
    decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
  ) {
    let allowed =
      !opened && navigationAction.targetFrame?.isMainFrame == true
      && navigationAction.request.url?.absoluteString == bodyOrigin + "index.html"
    if allowed { opened = true }
    decisionHandler(allowed ? .allow : .cancel)
  }

  /// The page is there; its modules may still be on their way.
  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    loaded = true
    send()
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    loadFailed(navigation, error)
  }

  func webView(
    _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
    withError error: Error
  ) {
    loadFailed(navigation, error)
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { processEnded() }
}

/// The web view keeps its message handler, so that one must not keep the view.
@MainActor
private final class BodyMessages: NSObject, WKScriptMessageHandler {
  weak var surface: BodySurface?

  func userContentController(
    _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
  ) {
    surface?.receive(message)
  }
}

/// A file the page may ask for: where it is in the app, and its type.
private struct BodyFile: Sendable {
  let url: URL
  let mime: String

  /// Every address the page can load.
  static func all() -> [String: BodyFile] {
    var files: [String: BodyFile] = [:]
    let bundle = Bundle.main.bundleURL
    func asset(_ name: String) -> URL {
      bundle.appendingPathComponent(FlutterDartProject.lookupKey(forAsset: name))
    }
    for name in [
      "index.html", "runtime.css", "runtime.js", "protocol.js", "renderer.js", "material.js",
      "motion.js", "source-geometry.js", "regions.js",
    ] {
      let mime: String
      switch (name as NSString).pathExtension {
      case "html": mime = "text/html"
      case "css": mime = "text/css"
      default: mime = "application/javascript"
      }
      files[bodyOrigin + name] = BodyFile(url: asset("assets/character_body/\(name)"), mime: mime)
    }
    files[bodyOrigin + "SpaceMono-Regular.ttf"] = BodyFile(
      url: asset("assets/google_fonts/SpaceMono-Regular.ttf"), mime: "font/ttf")
    // One figure serves both styles until a female figure exists. Xcode copies
    // Android's folder `body_models` into the app as it is.
    for style in ["male", "female"] {
      for (name, mime) in [
        ("body.mesh.json", "application/json"),
        ("body.mesh.bin", "application/octet-stream"),
        ("regions.png", "image/png"),
      ] {
        files[bodyOrigin + "models/\(style)/\(name)"] = BodyFile(
          url: bundle.appendingPathComponent("body_models/figure/\(name)"), mime: mime)
      }
    }
    return files
  }
}

/// Answers the page's requests. A stopped task must not be answered any more:
/// WebKit ends the app over it. So tasks are answered on the main thread only,
/// where they are also stopped, and only while they are in `tasks`. The number
/// is given once, where the identity of a task that is gone can come back.
@MainActor
private final class BodyFileServer: NSObject, WKURLSchemeHandler {
  private static let headers = [
    "Cache-Control": "no-store",
    "X-Content-Type-Options": "nosniff",
    "Content-Security-Policy":
      "default-src 'none'; script-src 'self'; style-src 'self'; font-src 'self'; img-src 'self'; connect-src 'self'; worker-src 'none'; frame-src 'none'; base-uri 'none'; form-action 'none'",
  ]

  private let files: [String: BodyFile]
  private let worker = DispatchQueue(
    label: "dev.animusstudio.alkion.character-body", qos: .userInitiated)
  private var tasks: [Int: any WKURLSchemeTask] = [:]
  private var lastTask = 0

  init(_ files: [String: BodyFile]) {
    self.files = files
    super.init()
  }

  func forgetTasks() { tasks.removeAll() }

  func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
    lastTask += 1
    let id = lastTask
    tasks[id] = urlSchemeTask
    let request = urlSchemeTask.request
    guard request.httpMethod == "GET", let address = request.url?.absoluteString,
      let file = files[address]
    else {
      refuse(id, 403)
      return
    }
    // The figure is 6 MB.
    worker.async {
      let data = try? Data(contentsOf: file.url)
      DispatchQueue.main.async {
        guard let data else {
          self.refuse(id, 404)
          return
        }
        let text =
          file.mime.hasPrefix("text/")
          || ["application/javascript", "application/json"].contains(file.mime)
        var headers = Self.headers
        headers["Content-Type"] = text ? "\(file.mime); charset=utf-8" : file.mime
        headers["Content-Length"] = String(data.count)
        self.answer(id, 200, headers, data)
      }
    }
  }

  func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
    tasks = tasks.filter { $0.value !== urlSchemeTask }
  }

  private func refuse(_ id: Int, _ code: Int) {
    #if DEBUG
      let address = tasks[id]?.request.url?.absoluteString ?? "a stopped request"
      bodyLog.error("\(code) for \(address, privacy: .public)")
    #endif
    answer(
      id, code, ["Cache-Control": "no-store", "Content-Type": "text/plain; charset=utf-8"], Data())
  }

  private func answer(
    _ id: Int, _ code: Int, _ headers: [String: String], _ data: Data
  ) {
    guard let task = tasks.removeValue(forKey: id) else { return }
    guard let url = task.request.url,
      let response = HTTPURLResponse(
        url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: headers)
    else {
      task.didFailWithError(URLError(.badServerResponse))
      return
    }
    task.didReceive(response)
    task.didReceive(data)
    task.didFinish()
  }
}

private let bodyLog = Logger(subsystem: "dev.animusstudio.alkion", category: "body")

// The guard of `BodyPickGuard.java` and `validateDisplay` in
// `CharacterBodyView.kt`: exact keys, types and ranges, before anything is
// passed on.

private let bodyProtocol: Int64 = 5
private let bodyRegions: Set<String> = [
  "chest", "back", "shoulders", "quads", "hamstrings", "calves", "biceps", "triceps", "glutes",
  "core", "forearms", "adductors", "abductors",
]

/// True and false are numbers too for Objective-C; here they are not.
private func bodyFlag(_ value: Any?) -> Bool? {
  guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
    return nil
  }
  return number.boolValue
}

private func bodyNumber(_ value: Any?) -> Double? {
  guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
    number.doubleValue.isFinite
  else { return nil }
  return number.doubleValue
}

/// A whole number that JavaScript holds exactly.
private func bodyInteger(_ value: Any?) -> Int64? {
  guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
    !CFNumberIsFloatType(number as CFNumber),
    (0...9_007_199_254_740_991).contains(number.int64Value)
  else { return nil }
  return number.int64Value
}

private func bodyAngle(_ value: Any?) -> Double? {
  guard let angle = bodyNumber(value), angle >= 0, angle < Double.pi * 2 else { return nil }
  return angle
}

/// Which drawn frame a pick is about.
private struct BodyFrame: Equatable {
  static let keys = ["generation", "frame", "load", "layout"]

  let numbers: [Int64]

  init?(_ message: [String: Any]) {
    numbers = Self.keys.compactMap { bodyInteger(message[$0]) }
    guard numbers.count == Self.keys.count else { return nil }
  }

  var generation: Int64 { numbers[0] }

  var message: [String: Any] {
    Dictionary(uniqueKeysWithValues: zip(Self.keys, numbers.map { $0 as Any }))
  }
}

private struct BodyPick {
  static let keys: Set<String> = [
    "version", "id", "generation", "frame", "load", "layout", "x", "y",
  ]

  let message: [String: Any]
  let id: Int64
  let frame: BodyFrame

  init?(_ raw: Any?) {
    guard let map = raw as? [String: Any], Set(map.keys) == Self.keys,
      bodyInteger(map["version"]) == bodyProtocol, let id = bodyInteger(map["id"]),
      let frame = BodyFrame(map),
      ["x", "y"].allSatisfy({ key in
        bodyNumber(map[key]).map { $0 >= 0 && $0 < 1 } ?? false
      })
    else { return nil }
    message = map
    self.id = id
    self.frame = frame
  }
}

private struct BodyDisplay {
  static let keys: Set<String> = [
    "version", "style", "scores", "neutral", "accent", "background", "theme", "visible", "reduced",
    "compact", "paused", "yaw", "turn", "command", "revision", "retry",
  ]
  static let viewKeys: Set<String> = ["zoom", "x", "y", "pitch"]
  static let interactionKeys: Set<String> = ["enabled", "selected", "generation"]
  static let maxPitch = Double.pi / 4

  let message: NSDictionary
  let visible: Bool
  let paused: Bool
  let picking: Bool
  let generation: Int64?

  init?(_ raw: Any?) {
    guard let map = raw as? [String: Any],
      Set(map.keys).subtracting(["interaction", "view"]) == Self.keys,
      bodyInteger(map["version"]) == bodyProtocol,
      let style = map["style"] as? String, ["male", "female"].contains(style),
      let theme = map["theme"] as? String, ["light", "dark"].contains(theme),
      let visible = bodyFlag(map["visible"]), let paused = bodyFlag(map["paused"]),
      bodyFlag(map["reduced"]) != nil, bodyFlag(map["compact"]) != nil,
      ["neutral", "accent", "background"].allSatisfy({ Self.isColor(map[$0]) }),
      Self.areScores(map["scores"]),
      bodyAngle(map["yaw"]) != nil, bodyAngle(map["turn"]) != nil,
      ["command", "revision", "retry"].allSatisfy({ bodyInteger(map[$0]) != nil })
    else { return nil }
    if let view = map["view"], !Self.isView(view) { return nil }
    var picking = false
    var generation: Int64?
    if let raw = map["interaction"] {
      guard let interaction = raw as? [String: Any],
        Set(interaction.keys) == Self.interactionKeys,
        let enabled = bodyFlag(interaction["enabled"]),
        let number = bodyInteger(interaction["generation"])
      else { return nil }
      if !(interaction["selected"] is NSNull) {
        guard enabled, let selected = interaction["selected"] as? String,
          bodyRegions.contains(selected)
        else { return nil }
      }
      picking = enabled
      generation = number
    }
    message = NSDictionary(dictionary: map)
    self.visible = visible
    self.paused = paused
    self.picking = picking
    self.generation = generation
  }

  private static func isColor(_ raw: Any?) -> Bool {
    guard let channels = raw as? [Any], channels.count == 3 else { return false }
    return channels.allSatisfy { bodyInteger($0).map { $0 <= 255 } ?? false }
  }

  private static func areScores(_ raw: Any?) -> Bool {
    guard let scores = raw as? [String: Any], Set(scores.keys) == bodyRegions else { return false }
    return scores.values.allSatisfy { bodyNumber($0).map { (0...1).contains($0) } ?? false }
  }

  /// Zoom 1 to 3, moved no further than the zoom reaches, tilted at most 45°.
  private static func isView(_ raw: Any) -> Bool {
    guard let view = raw as? [String: Any], Set(view.keys) == viewKeys,
      let zoom = bodyNumber(view["zoom"]), (1...3).contains(zoom),
      let x = bodyNumber(view["x"]), let y = bodyNumber(view["y"]),
      let pitch = bodyNumber(view["pitch"])
    else { return false }
    return abs(x) <= (zoom - 1) / 2 && abs(y) <= (zoom - 1) / 2 && abs(pitch) <= maxPitch
  }
}
