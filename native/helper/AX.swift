// The accessibility API, and the few system calls behind it.
import ApplicationServices
import Cocoa

struct Failure: Error { let message: String }

struct Key: Hashable {
  let element: AXUIElement
  static func == (a: Key, b: Key) -> Bool { CFEqual(a.element, b.element) }
  func hash(into hasher: inout Hasher) { hasher.combine(CFHash(element)) }
}

func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e6 }
func pause(_ ms: Double) { if ms > 0 { usleep(UInt32(ms * 1000)) } }

func attribute(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
  var out: CFTypeRef?
  return AXUIElementCopyAttributeValue(e, name as CFString, &out) == .success ? out : nil
}
func element(_ e: AXUIElement, _ name: String) -> AXUIElement? {
  guard let v = attribute(e, name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
  return (v as! AXUIElement)
}
func elements(_ e: AXUIElement, _ name: String) -> [AXUIElement] { attribute(e, name) as? [AXUIElement] ?? [] }
func text(_ e: AXUIElement, _ name: String) -> String { attribute(e, name) as? String ?? "" }
func set(_ e: AXUIElement, _ name: String, _ value: CFTypeRef) -> Bool { AXUIElementSetAttributeValue(e, name as CFString, value) == .success }
/// A press that opens a dialog answers late or not at all, though it worked.
func act(_ e: AXUIElement, _ name: String) -> Bool {
  let r = AXUIElementPerformAction(e, name as CFString)
  return r == .success || r == .cannotComplete
}
func actions(_ e: AXUIElement) -> [String] {
  var out: CFArray?
  return AXUIElementCopyActionNames(e, &out) == .success ? out as? [String] ?? [] : []
}
func many(_ e: AXUIElement, _ names: CFArray) -> [AnyObject]? {
  var out: CFArray?
  guard AXUIElementCopyMultipleAttributeValues(e, names, AXCopyMultipleAttributeOptions(), &out) == .success else { return nil }
  let v = out as? [AnyObject]
  return v?.count == CFArrayGetCount(names) ? v : nil
}
func frame(_ e: AXUIElement) -> CGRect? {
  guard let v = many(e, ["AXPosition", "AXSize"] as CFArray), CFGetTypeID(v[0]) == AXValueGetTypeID(), CFGetTypeID(v[1]) == AXValueGetTypeID() else { return nil }
  var point = CGPoint.zero, size = CGSize.zero
  guard AXValueGetValue(v[0] as! AXValue, .cgPoint, &point), AXValueGetValue(v[1] as! AXValue, .cgSize, &size) else { return nil }
  return size.width > 0 && size.height > 0 ? CGRect(origin: point, size: size) : nil
}
func plain(_ v: AnyObject) -> String {
  if let s = v as? String { return s }
  if CFGetTypeID(v) != AXValueGetTypeID(), CFGetTypeID(v) != AXUIElementGetTypeID(), let n = v as? NSNumber { return n.stringValue }
  return ""
}

/// The query screen readers use to jump about a page. Browsers answer it in one trip however long the page is,
/// where walking the tree takes one trip for every element.
func search(_ web: AXUIElement, _ keys: [String] = ["AXAnyTypeSearchKey"], text: String? = nil, visible: Bool = false, limit: Int) -> [AXUIElement]? {
  var query: [String: Any] = ["AXDirection": "AXDirectionNext", "AXResultsLimit": limit, "AXSearchKey": keys, "AXVisibleOnly": visible, "AXImmediateDescendantsOnly": false]
  if let text { query["AXSearchText"] = text }
  var out: CFTypeRef?
  guard AXUIElementCopyParameterizedAttributeValue(web, "AXUIElementsForSearchPredicate" as CFString, query as CFDictionary, &out) == .success else { return nil }
  return out as? [AXUIElement]
}

// Not in the public headers. Without them clicks at a point and quick screenshots are not to be had.
func symbol<T>(_ name: String, _ type: T.Type) -> T? {
  dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: type) }
}
let windowOf = symbol("_AXUIElementGetWindow", (@convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError).self)
let setWindowLocation = symbol("CGEventSetWindowLocation", (@convention(c) (CGEvent, CGPoint) -> Void).self)
// ScreenCaptureKit lists every window first, which can take seconds. This takes 8 ms.
private let createImage = symbol("CGWindowListCreateImage", (@convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?).self)

/// Pictures of one window. The fast call takes 8 ms, but only one process of a terminal may use it: a second one makes
/// both hang for 30 s, taking turns or not. So the first helper to ask keeps it, and others get no quick looks and
/// use the system's own tool for a screenshot.
enum Camera {
  private static let lock = Darwin.open(NSTemporaryDirectory() + "pi-fast-cu.camera", O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
  private static var mine = false
  private static let queue = DispatchQueue(label: "camera")
  private static var blindUntil = 0.0
  static var asleep: Bool { CGDisplayIsAsleep(CGMainDisplayID()) != 0 }
  static func take(_ window: CGWindowID, patience: Double = 400) -> CGImage? {
    if !mine { mine = flock(lock, LOCK_EX | LOCK_NB) == 0 }
    guard mine, let createImage, now() > blindUntil, !asleep else { return nil }
    // 8: this window only. 1 | 16: without its shadow, one pixel per point.
    let done = DispatchSemaphore(value: 0)
    var image: CGImage?
    queue.async { image = createImage(.null, 8, window, 1 | 16)?.takeRetainedValue(); done.signal() }
    if done.wait(timeout: .now() + .milliseconds(Int(patience))) == .timedOut { blindUntil = now() + 20000; debug("no picture in time"); return nil }
    return image
  }
}

extension Camera {
  /// A tenth of a second, and always free.
  static func ask(_ window: CGWindowID) -> CGImage? {
    let file = NSTemporaryDirectory() + "pi-fast-cu-\(getpid()).png"
    defer { unlink(file) }
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-o", "-l\(window)", file]
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return nil }
    let until = now() + 4000
    while p.isRunning { if now() > until { p.terminate(); return nil }; pause(5) }
    return NSImage(contentsOfFile: file)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
  }
}

let environment = ProcessInfo.processInfo.environment
let debugLog = environment["PI_FAST_CU_DEBUG"].flatMap { fopen($0, "a") }
func debug(_ s: @autoclosure () -> String) {
  if let debugLog { fputs("\(Int(Date().timeIntervalSince1970 * 1000)) \(s().replacingOccurrences(of: "\n", with: " "))\n", debugLog); fflush(debugLog) }
}

/// The agent's cursor, drawn by another process. Told, never asked: when it falls behind, the event is dropped.
/// Steps only leave word here. Finding out where an element is happens on the side, and no step waits for it.
enum Cursor {
  private static let queue = DispatchQueue(label: "cursor", qos: .utility)
  private static let late = 300.0
  static let pipe: Int32 = {
    signal(SIGPIPE, SIG_IGN)
    guard environment["PI_FAST_CU_CURSOR"] != "0" else { return -1 }
    let p = Process(), input = Pipe()
    p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent().appendingPathComponent("cursor")
    p.standardInput = input; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return -1 }
    let fd = dup(input.fileHandleForWriting.fileDescriptor)
    _ = fcntl(fd, F_SETFL, O_NONBLOCK); _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
    return fd
  }()
  static func tell(_ p: CGPoint, _ window: CGWindowID, _ act: String) {
    guard pipe >= 0 else { return }
    queue.async { send(p, window, act) }
  }
  /// The middle of an element. It may be gone by the time it is looked at, and then nothing is shown.
  static func tell(_ e: AXUIElement, _ act: String) {
    guard pipe >= 0 else { return }
    let asked = now()
    queue.async {
      var id: CGWindowID = 0
      guard now() - asked < late, let f = frame(e), let w = element(e, "AXWindow"), let around = frame(w), around.intersects(f), windowOf?(w, &id) == .success, id != 0, now() - asked < late else { return }
      send(CGPoint(x: f.midX, y: f.midY), id, act)
    }
  }
  /// The window the agent works in gets a line around it.
  static func hold(_ w: AXUIElement?) {
    guard pipe >= 0, let w else { return }
    queue.async {
      var id: CGWindowID = 0
      if windowOf?(w, &id) == .success, id != 0 { write("{\"window\":\(id),\"act\":\"hold\"}\n") }
    }
  }
  /// The agent is done.
  static func hide() {
    guard pipe >= 0 else { return }
    queue.async { write("{\"act\":\"hide\"}\n") }
  }
  private static func write(_ line: String) { _ = line.withCString { Darwin.write(pipe, $0, strlen($0)) } }
  private static func send(_ p: CGPoint, _ window: CGWindowID, _ act: String) {
    guard p.x.isFinite, p.y.isFinite else { return }
    write("{\"x\":\(p.x),\"y\":\(p.y),\"window\":\(window),\"act\":\"\(act)\"}\n")
  }
}

/// Borrows the clipboard: what was on it is put back, and clipboard managers are asked not to keep what passes.
final class Clipboard: NSObject, NSPasteboardItemDataProvider {
  let board = NSPasteboard.general
  var words = "", rich: String?, asked = 0.0
  let saved: [NSPasteboardItem]
  override init() {
    saved = (board.pasteboardItems ?? []).map { old in
      let item = NSPasteboardItem()
      for type in old.types { if let data = old.data(forType: type) { item.setData(data, forType: type) } }
      return item
    }
    super.init()
  }
  /// The text is handed over when the app asks for it, which tells when it has been taken.
  func put(_ s: String, html: Bool) {
    let item = NSPasteboardItem()
    // A table without a border arrives without lines, which nobody means.
    let lined = s.replacingOccurrences(of: "<table(?![^>]*border)", with: "<table border=\"1\" style=\"border-collapse:collapse\"", options: [.regularExpression, .caseInsensitive])
    rich = html ? "<meta charset=\"utf-8\">" + lined : nil
    words = html ? s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression) : s
    item.setDataProvider(self, forTypes: html ? [.html, .string] : [.string])
    for mark in ["org.nspasteboard.TransientType", "org.nspasteboard.ConcealedType", "org.nspasteboard.AutoGeneratedType"] { item.setData(Data(), forType: .init(mark)) }
    board.clearContents(); board.writeObjects([item])
  }
  func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
    item.setString(type == .html ? rich ?? words : words, forType: type)
    asked = now()
  }
  /// Waits until the app has read it. False when it never did.
  func taken(within most: Double) -> Bool {
    let start = now()
    while now() - start < most {
      RunLoop.current.run(until: Date().addingTimeInterval(0.01))
      if asked > 0, now() - asked > 80, now() - start > 120 { return true }
    }
    return asked > 0
  }
  func restore() { board.clearContents(); if !saved.isEmpty { board.writeObjects(saved) } }
}
