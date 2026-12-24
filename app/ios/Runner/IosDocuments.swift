import CryptoKit
import Flutter
import UIKit
import UniformTypeIdentifiers
import os

/// The iOS side of `lib/files/platform_documents.dart`, with the calls,
/// receipts and error names of `AndroidDocuments.kt`. A chosen file is taken
/// into a private completed copy, and a saved one is read back from where the
/// person put it, so nothing is reported before its bytes were seen.
@MainActor
final class IosDocuments: NSObject {
  private static let maxBytes: Int64 = 512 * 1024 * 1024

  private let channel: FlutterMethodChannel
  private let worker = DispatchQueue(
    label: "dev.animusstudio.alkion.documents", qos: .userInitiated)
  private var pending: Request?

  @MainActor
  private final class Request {
    init(_ result: @escaping FlutterResult, creates: Bool = false) {
      self.result = result
      self.creates = creates
    }

    let result: FlutterResult
    let creates: Bool
    /// The copy the export dialog reads; the staged source stays.
    var exportCopy: URL?
    /// Set only while the dialog still owes its one answer.
    var picker: UIDocumentPickerViewController?
    var receive: (@Sendable (URL) throws -> DocumentReceipt)?
  }

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: "dev.animusstudio.alkion/documents", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterError(code: "document_interrupted", message: nil, details: nil))
        return
      }
      self.handle(call, result)
    }
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    do {
      guard pending == nil else { throw DocumentRefusal("document_busy") }
      let arguments = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "stage":
        let request = Request(result)
        run(request, { try StagingFolder.make() }) { folder in
          self.complete(request, ["root": folder.root, "path": folder.path])
        }
      case "open":
        try open(arguments, result)
      case "create":
        try create(arguments, result)
      default:
        result(FlutterMethodNotImplemented)
      }
    } catch {
      result(FlutterError(code: DocumentRefusal(error).category, message: nil, details: nil))
    }
  }

  private func open(_ arguments: [String: Any], _ result: @escaping FlutterResult) throws {
    let limit = try Self.limit(arguments)
    // The dialog offers every file; the types are only held to the contract.
    let given = arguments["mimeTypes"] ?? ["application/octet-stream"]
    guard let types = given as? [String], (1...8).contains(types.count),
      types.allSatisfy({ $0.utf16.count <= 100 && $0.contains("/") })
    else { throw DocumentRefusal("document_arguments_invalid") }
    let request = Request(result)
    run(request, { try StagingFolder.make() }) { folder in
      let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
      self.present(picker, for: request) { url in
        defer { removeSystemCopy(url) }
        return try folder.receive(url, limit: limit)
      }
    }
  }

  private func create(_ arguments: [String: Any], _ result: @escaping FlutterResult) throws {
    let limit = try Self.limit(arguments)
    let outgoing = try OutgoingDocument(arguments, limit: limit)
    let request = Request(result, creates: true)
    run(
      request,
      { () throws -> (folder: StagingFolder, copy: URL) in
        let folder = try StagingFolder.make()
        return (folder, try folder.prepare(outgoing))
      }
    ) { prepared in
      request.exportCopy = prepared.copy
      let picker = UIDocumentPickerViewController(forExporting: [prepared.copy], asCopy: true)
      self.present(picker, for: request) { url in
        try prepared.folder.readBack(url, outgoing)
      }
    }
  }

  private static func limit(_ arguments: [String: Any]) throws -> Int64 {
    guard let limit = (arguments["maxBytes"] as? NSNumber)?.int64Value else {
      throw DocumentRefusal("document_arguments_invalid")
    }
    guard (1...maxBytes).contains(limit) else { throw DocumentRefusal("document_resource_limit") }
    return limit
  }

  /// File work off the main thread, its outcome back on it.
  private func run<Value: Sendable>(
    _ request: Request,
    _ work: @escaping @Sendable () throws -> Value,
    then: @escaping @MainActor @Sendable (Value) -> Void
  ) {
    pending = request
    worker.async {
      let outcome = Result { try work() }
      DispatchQueue.main.async {
        switch outcome {
        case .success(let value): then(value)
        case .failure(let error): self.fail(request, error)
        }
      }
    }
  }

  private func present(
    _ picker: UIDocumentPickerViewController,
    for request: Request,
    receive: @escaping @Sendable (URL) throws -> DocumentReceipt
  ) {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    // Control Center or a call over the app makes its scene inactive.
    let scene =
      scenes.first { $0.activationState == .foregroundActive }
      ?? scenes.first { $0.activationState == .foregroundInactive }
    guard var presenter = (scene?.keyWindow ?? scene?.windows.first)?.rootViewController else {
      fail(request, DocumentRefusal("document_picker_unavailable"))
      return
    }
    while let presented = presenter.presentedViewController { presenter = presented }
    // An earlier dialog that is still closing would take this one with it.
    if presenter is UIDocumentPickerViewController || presenter.isBeingDismissed {
      fail(request, DocumentRefusal("document_busy"))
      return
    }
    request.picker = picker
    request.receive = receive
    picker.delegate = self
    // Some iOS versions report a swiped-away dialog only here. Others replace
    // this delegate with the dialog's own, which reports it as cancelled.
    picker.presentationController?.delegate = self
    presenter.present(picker, animated: true)
    // UIKit only logs a refused presentation, and no answer would follow.
    if picker.presentingViewController == nil {
      request.picker = nil
      fail(request, DocumentRefusal("document_picker_unavailable"))
    }
  }

  /// The request that waits for this dialog, once; nil for a late answer.
  private func answered(_ picker: UIViewController) -> Request? {
    guard let request = pending, request.picker === picker else { return nil }
    request.picker = nil
    return request
  }

  /// Nil is a cancelled dialog.
  private func complete(_ request: Request, _ answer: [String: Any]?) {
    guard pending === request else { return }
    finish(request)
    request.result(answer)
  }

  /// The named export copy is a duplicate; the staged source stays.
  private func finish(_ request: Request) {
    pending = nil
    if let copy = request.exportCopy { try? FileManager.default.removeItem(at: copy) }
  }

  private func fail(_ request: Request, _ error: Error) {
    guard pending === request else { return }
    finish(request)
    let refusal = DocumentRefusal(error)
    let detail = refusal.detail ?? "no detail"
    documentLog.error("\(refusal.category, privacy: .public): \(detail, privacy: .public)")
    let state =
      request.creates
      ? "The external copy may be incomplete; private originals are retained."
      : "The original document is unchanged; private staging is retained."
    request.result(
      FlutterError(
        code: refusal.category,
        message: refusal.detail.map { "\(state) (\($0))" } ?? state,
        details: ["externalMayBeIncomplete": request.creates]))
  }
}

extension IosDocuments: UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
  func documentPicker(
    _ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]
  ) {
    guard let request = answered(controller) else { return }
    guard urls.count == 1, urls[0].isFileURL, let receive = request.receive else {
      fail(request, DocumentRefusal("document_selection_invalid"))
      return
    }
    // The URL itself carries the permission, so it is passed on unchanged.
    let url = urls[0]
    run(request, { try receive(url) }) { receipt in
      self.complete(request, receipt.answer)
    }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    if let request = answered(controller) { complete(request, nil) }
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    if let request = answered(presentationController.presentedViewController) {
      complete(request, nil)
    }
  }
}

private let documentLog = Logger(subsystem: "dev.animusstudio.alkion", category: "documents")

/// A stable category, and at most an error's domain and code: never a path.
private struct DocumentRefusal: Error {
  let category: String
  let detail: String?

  init(_ category: String, _ detail: String? = nil) {
    self.category = category
    self.detail = detail
  }

  init(_ error: Error) {
    if let refusal = error as? DocumentRefusal {
      self = refusal
    } else {
      let error = error as NSError
      self.init("document_io_failed", "\(error.domain) \(error.code)")
    }
  }

  /// Read right after the failed call, before anything else sets `errno`.
  static func posix(_ category: String, _ code: Int32 = errno) -> DocumentRefusal {
    DocumentRefusal(category, "\(NSPOSIXErrorDomain) \(code)")
  }
}

private struct DocumentReceipt: Sendable {
  let root: String
  let path: String
  let name: String
  let file: CopiedFile

  var answer: [String: Any] {
    ["root": root, "path": path, "name": name, "length": file.length, "sha256": file.sha256]
  }
}

private struct CopiedFile: Sendable {
  /// The size the file system gave before the first read.
  let declared: Int64
  let length: Int64
  let sha256: String
}

/// The staged source of a save, as Dart described it.
private struct OutgoingDocument: Sendable {
  let path: String
  let filename: String
  let length: Int64
  let sha256: String
  let limit: Int64

  init(_ arguments: [String: Any], limit: Int64) throws {
    guard let length = (arguments["length"] as? NSNumber)?.int64Value else {
      throw DocumentRefusal("document_arguments_invalid")
    }
    let sha256 = arguments["sha256"] as? String ?? ""
    guard (0...limit).contains(length), sha256.count == 64,
      sha256.allSatisfy({ "0123456789abcdef".contains($0) })
    else { throw DocumentRefusal("document_source_changed") }
    let filename = arguments["filename"] as? String ?? ""
    // The name becomes a real file's, which the file system limits to 255 bytes.
    guard !filename.allSatisfy({ $0.isWhitespace }), filename.utf16.count <= 240,
      filename.utf8.count <= 255,
      !filename.unicodeScalars.contains(where: { $0.value < 32 || $0 == "/" || $0 == "\\" })
    else { throw DocumentRefusal("document_filename_invalid") }
    self.path = arguments["sourcePath"] as? String ?? ""
    self.filename = filename
    self.length = length
    self.sha256 = sha256
    self.limit = limit
  }

  func matches(_ file: CopiedFile) -> Bool { file.length == length && file.sha256 == sha256 }
}

/// One request's private folder below `alkion-documents`. Both paths are free
/// of links, as Dart demands.
private struct StagingFolder: Sendable {
  let root: String
  let path: String

  static func make() throws -> StagingFolder {
    let support = try FileManager.default.url(
      for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    // An iPhone gives a path below /var, the system's link to /private/var.
    // Only that part is resolved; a link at or below the root is refused.
    guard let parent = canonicalPath(support.path) else {
      throw DocumentRefusal.posix("document_staging_invalid")
    }
    let root = "\(parent)/alkion-documents"
    if mkdir(root, 0o700) == 0 {
      try flushFolder(parent)
    } else if errno != EEXIST {
      throw DocumentRefusal.posix("document_staging_failed")
    }
    guard fileType(root) == S_IFDIR else { throw DocumentRefusal("document_staging_invalid") }
    let path = "\(root)/\(UUID().uuidString.lowercased())"
    guard mkdir(path, 0o700) == 0 else { throw DocumentRefusal.posix("document_staging_failed") }
    try flushFolder(root)
    return StagingFolder(root: root, path: path)
  }

  /// The export dialog offers the file's own name, so the staged source is
  /// copied under the wanted one and held to its description on the way.
  func prepare(_ outgoing: OutgoingDocument) throws -> URL {
    let parts = outgoing.path.dropFirst(root.count + 1).split(
      separator: "/", omittingEmptySubsequences: false)
    guard outgoing.path.hasPrefix("\(root)/"), parts.count == 2,
      UUID(uuidString: String(parts[0])) != nil, parts[1] == "source.complete",
      canonicalPath(outgoing.path) == outgoing.path, fileType(outgoing.path) == S_IFREG
    else { throw DocumentRefusal("document_staging_invalid") }
    let copy = "\(path)/\(outgoing.filename)"
    let copied = try copyFile(
      from: outgoing.path, to: copy, limit: outgoing.limit, readFailure: "document_io_failed")
    guard outgoing.matches(copied) else { throw DocumentRefusal("document_source_changed") }
    return URL(fileURLWithPath: copy)
  }

  func receive(_ url: URL, limit: Int64) throws -> DocumentReceipt {
    let receipt = try take(url, as: "input", limit: limit)
    guard receipt.file.length == receipt.file.declared else {
      throw DocumentRefusal("document_length_mismatch")
    }
    return receipt
  }

  func readBack(_ url: URL, _ outgoing: OutgoingDocument) throws -> DocumentReceipt {
    // Only bytes outside the private folders prove that the person has a copy.
    if let saved = canonicalPath(url.path), saved.hasPrefix("\(root)/") {
      throw DocumentRefusal("document_selection_invalid")
    }
    let receipt = try take(url, as: "readback", limit: outgoing.limit)
    guard outgoing.matches(receipt.file) else {
      throw DocumentRefusal("document_readback_mismatch")
    }
    return receipt
  }

  private func take(_ url: URL, as stem: String, limit: Int64) throws -> DocumentReceipt {
    let partial = "\(path)/\(stem).partial"
    let complete = "\(path)/\(stem).complete"
    let file = try readProvided(url) { readable in
      try copyFile(
        from: readable.path, to: partial, limit: limit,
        readFailure: "document_provider_read_failed")
    }
    guard renamex_np(partial, complete, UInt32(RENAME_EXCL)) == 0 else {
      let code = errno
      throw DocumentRefusal.posix(
        code == EEXIST ? "document_staging_collision" : "document_staging_failed", code)
    }
    try flushFolder(path)
    let name = url.lastPathComponent.unicodeScalars.filter { $0.value >= 32 }
    return DocumentReceipt(
      root: root, path: complete, name: String(String(name).prefix(240)), file: file)
  }
}

/// Reads a file another app or the system owns. Apple does not say whether a
/// file just exported may be read, so the read is tried even without the
/// scoped permission, and a refusal keeps its domain and code.
private func readProvided<Value>(_ url: URL, _ read: (URL) throws -> Value) throws -> Value {
  let scoped = url.startAccessingSecurityScopedResource()
  defer { if scoped { url.stopAccessingSecurityScopedResource() } }
  documentLog.notice("provider read, scoped permission \(scoped, privacy: .public)")
  var outcome: Result<Value, Error>?
  var refused: NSError?
  NSFileCoordinator(filePresenter: nil).coordinate(
    readingItemAt: url, options: [], error: &refused
  ) { readable in
    outcome = Result { try read(readable) }
  }
  guard let outcome else {
    throw DocumentRefusal(
      "document_provider_read_failed",
      "coordination \(refused?.domain ?? "unknown") \(refused?.code ?? 0)")
  }
  return try outcome.get()
}

/// Streams a bounded copy into a new file and flushes it. A failure leaves the
/// partial file and never changes the source.
private func copyFile(
  from source: String, to target: String, limit: Int64, readFailure: String
) throws -> CopiedFile {
  let input = open(source, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
  guard input >= 0 else { throw DocumentRefusal.posix(readFailure) }
  defer { close(input) }
  var info = stat()
  guard fstat(input, &info) == 0 else { throw DocumentRefusal.posix(readFailure) }
  guard info.st_mode & S_IFMT == S_IFREG else {
    throw DocumentRefusal("document_selection_invalid")
  }
  let declared = Int64(info.st_size)
  guard declared <= limit else { throw DocumentRefusal("document_resource_limit") }

  let output = open(target, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
  guard output >= 0 else {
    let code = errno
    throw DocumentRefusal.posix(
      code == EEXIST ? "document_staging_collision" : "document_staging_failed", code)
  }
  defer { close(output) }
  var hash = SHA256()
  var length: Int64 = 0
  var buffer = [UInt8](repeating: 0, count: 64 * 1024)
  while true {
    let count = buffer.withUnsafeMutableBytes { read(input, $0.baseAddress, $0.count) }
    if count < 0 {
      if errno == EINTR { continue }
      throw DocumentRefusal.posix(readFailure)
    }
    if count == 0 { break }
    length += Int64(count)
    guard length <= limit else { throw DocumentRefusal("document_resource_limit") }
    try buffer.withUnsafeBytes { bytes in
      hash.update(bufferPointer: UnsafeRawBufferPointer(rebasing: bytes[..<count]))
      var written = 0
      while written < count {
        let step = write(output, bytes.baseAddress! + written, count - written)
        if step < 0 {
          if errno == EINTR { continue }
          throw DocumentRefusal.posix("document_io_failed")
        }
        written += step
      }
    }
  }
  try flush(output)
  let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
  return CopiedFile(declared: declared, length: length, sha256: digest)
}

/// `fsync` on Apple systems leaves the bytes in the drive's own cache; a file
/// system without the full flush still gets it.
private func flush(_ descriptor: Int32) throws {
  guard fcntl(descriptor, F_FULLFSYNC) != -1 || fsync(descriptor) == 0 else {
    throw DocumentRefusal.posix("document_io_failed")
  }
}

private func flushFolder(_ path: String) throws {
  let descriptor = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
  guard descriptor >= 0 else { throw DocumentRefusal.posix("document_staging_invalid") }
  defer { close(descriptor) }
  try flush(descriptor)
}

/// realpath(3), because `resolvingSymlinksInPath` drops /private and Dart
/// compares with the path that keeps it.
private func canonicalPath(_ path: String) -> String? {
  guard let resolved = realpath(path, nil) else { return nil }
  defer { free(resolved) }
  return String(cString: resolved)
}

/// The type of the entry itself; a link is a link.
private func fileType(_ path: String) -> mode_t? {
  var info = stat()
  return lstat(path, &info) == 0 ? info.st_mode & S_IFMT : nil
}

/// The dialog hands over a copy in this app's temporary folder. Only a file
/// there is removed; anything else belongs to someone.
private func removeSystemCopy(_ url: URL) {
  guard let copy = canonicalPath(url.path),
    let temporary = canonicalPath(NSTemporaryDirectory()), copy.hasPrefix("\(temporary)/")
  else { return }
  unlink(copy)
}
