// cursor: draws the agent's own cursor, and a line around the window it works in. It is only a picture: it never touches the real pointer,
// takes no clicks, and never becomes active. Nothing waits for it.
//
// One line per event on stdin, in screen points from the top left of the main display:
//   {"x":100,"y":200,"window":123,"act":"click"}   act: move | click | drag | type
//   {"window":123,"act":"hold"}                   the agent works in this window: only the line
//   {"act":"hide"}                                the agent is done
// The arrow goes there, stops and clicks, in its own time. In a quick run it passes over some places.
import Cocoa
import QuartzCore

let idleSeconds = 4.0
let holdSeconds = 30.0  // the line stays while the model thinks
let accent = NSColor(red: 0.20, green: 0.47, blue: 1, alpha: 1)
let testing = ProcessInfo.processInfo.environment["CURSOR_TEST"] != nil

final class Panel: NSPanel {
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

/// Without the animation that layers otherwise add to every change.
func still(_ change: () -> Void) {
  CATransaction.begin(); CATransaction.setDisableActions(true); change(); CATransaction.commit()
}

/// The window server tells when a window moves, changes size, is hidden, shown, closed or put in another order, so
/// nothing has to look while it stays as it is. Undocumented: without it, a timer looks now and then.
enum Watch {
  private typealias Told = @convention(c) (UInt32, UnsafeMutableRawPointer?, Int, UnsafeMutableRawPointer?, Int32) -> Void
  private static let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
  private static func symbol<T>(_ name: String, _ type: T.Type) -> T? { dlsym(sky, name).map { unsafeBitCast($0, to: type) } }
  private static let request = symbol("SLSRequestNotificationsForWindows", (@convention(c) (Int32, UnsafePointer<UInt32>, Int32) -> Int32).self)
  private static let connection: Int32? = {
    guard request != nil, let main = symbol("SLSMainConnectionID", (@convention(c) () -> Int32).self),
      let register = symbol("SLSRegisterNotifyProc", (@convention(c) (Told, UInt32, UnsafeMutableRawPointer?) -> Int32).self) else { return nil }
    // closed, moved, resized, reordered, shown, hidden
    for event in [804, 806, 807, 808, 815, 816] as [UInt32] where register({ _, _, _, _, _ in cursor.changed() }, event, nil) != 0 { return nil }
    return main()
  }()
  private static var timer: Timer?
  static func only(_ window: Int) {
    var id = UInt32(window)
    if let connection, request!(connection, &id, window > 0 ? 1 : 0) == 0 { return }
    timer?.invalidate(); timer = nil
    if window > 0 { timer = Timer(timeInterval: 0.2, repeats: true) { _ in cursor.follow() }; RunLoop.main.add(timer!, forMode: .common) }
  }
}

final class Cursor: NSObject {
  // As large as the screen and see-through. Only what is drawn on it moves, so the window itself never has to.
  let panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
  let arrow = CAShapeLayer(), line = CALayer(), root = CALayer()
  var hand: Hand?, link: CADisplayLink?, showing = 0
  var target = 0, due = false, over: Timer?

  override init() {
    super.init()
    panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
    panel.ignoresMouseEvents = true; panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
    panel.sharingType = testing ? .readOnly : .none  // left out of the agent's own screenshots
    panel.collectionBehavior = [.ignoresCycle, .transient, .fullScreenAuxiliary]
    let view = NSView(); view.wantsLayer = true; panel.contentView = view
    root.isGeometryFlipped = true; root.anchorPoint = .zero; view.layer!.addSublayer(root)

    // y down, the tip at zero
    let corners = [CGPoint(x: 0, y: 0), CGPoint(x: 4.6, y: 16.4), CGPoint(x: 8.2, y: 9.4), CGPoint(x: 15.6, y: 7.0)], round: [CGFloat] = [1.4, 1.6, 1.8, 1.6]
    let path = CGMutablePath()
    path.move(to: CGPoint(x: (corners[3].x + corners[0].x) / 2, y: (corners[3].y + corners[0].y) / 2))
    for i in 0..<4 { path.addArc(tangent1End: corners[i], tangent2End: corners[(i + 1) % 4], radius: round[i]) }
    path.closeSubpath()
    arrow.path = path; arrow.fillColor = accent.cgColor
    arrow.strokeColor = NSColor.white.cgColor; arrow.lineWidth = 1.5; arrow.lineJoin = .round
    arrow.shadowOpacity = 0.22; arrow.shadowRadius = 4; arrow.shadowOffset = CGSize(width: 0, height: 2)
    arrow.opacity = 0
    line.borderColor = accent.withAlphaComponent(0.85).cgColor; line.borderWidth = 3
    line.cornerRadius = 16; line.cornerCurve = .continuous; line.isHidden = true
    root.addSublayer(line); root.addSublayer(arrow)
    retina()
  }

  func retina() { for l in [arrow, line] { l.contentsScale = panel.screen?.backingScaleFactor ?? 2 } }

  /// Puts the panel over the screen that holds a point, or over all of them where windows can lie across.
  func cover(_ p: CGPoint) {
    let screens = NSScreen.screens, height = screens.first?.frame.height ?? 0
    guard let one = screens.first(where: { $0.frame.contains(NSPoint(x: p.x, y: height - p.y)) }) ?? screens.first else { return }
    let f = NSScreen.screensHaveSeparateSpaces ? one.frame : screens.reduce(one.frame) { $0.union($1.frame) }
    guard f != panel.frame else { return }
    panel.setFrame(f, display: false)
    // The layer counts as the screen does: points from the top left of the main display.
    still { root.frame = CGRect(origin: .zero, size: f.size); root.bounds.origin = CGPoint(x: f.minX, y: height - f.maxY) }
    retina()
  }

  func add(_ p: CGPoint, window: Int, act: String) {
    let t = CACurrentMediaTime()
    // Right above the target window, so what covers the window covers the cursor too.
    hold(window)
    if window == 0 { cover(p); panel.orderFrontRegardless() }
    if hand == nil { hand = Hand(at: CGPoint(x: p.x + 36, y: p.y + 28)) }
    hand!.go(p, click: act == "click" || act == "type", at: t)
    show()
    if link == nil {
      still { arrow.position = hand!.position }
      link = panel.contentView!.displayLink(target: self, selector: #selector(tick)); link!.add(to: .main, forMode: .common)
    }
  }

  /// The agent works in this window.
  func hold(_ window: Int) {
    if window != target { target = window; still { line.isHidden = true }; Watch.only(window) }
    over?.invalidate()
    over = window > 0 ? Timer.scheduledTimer(withTimeInterval: holdSeconds, repeats: false) { [unowned self] _ in hold(0) } : nil
    follow()
  }

  /// Many changes at once are looked at once.
  func changed() {
    if due { return }
    due = true
    DispatchQueue.main.async { [self] in due = false; follow() }
  }

  /// Puts the line around the target window, and the panel right above it: a click on the window, say, raises it over the panel.
  func follow() {
    guard target > 0 else {
      still { line.isHidden = true }
      if hand == nil { panel.orderOut(nil) }
      return
    }
    let list = CGWindowListCopyWindowInfo([.optionOnScreenAboveWindow, .optionIncludingWindow], CGWindowID(target)) as? [[String: Any]] ?? []
    let number = kCGWindowNumber as String
    guard let it = list.first(where: { $0[number] as? Int == target }), let bounds = it[kCGWindowBounds as String] as? NSDictionary, let f = CGRect(dictionaryRepresentation: bounds) else {
      // Closed, hidden, minimized or on another Space. Ordered in again later, the panel comes to the Space then in view.
      still { line.isHidden = true }
      panel.orderOut(nil)
      return
    }
    cover(CGPoint(x: f.midX, y: f.midY))
    if line.isHidden || line.frame != f {
      // At rest, the arrow goes along with the window.
      if !line.isHidden, let at = hand?.position, link == nil {
        hand = Hand(at: CGPoint(x: at.x + f.minX - line.frame.minX, y: at.y + f.minY - line.frame.minY))
        still { arrow.position = hand!.position }
      }
      still { line.frame = f; line.isHidden = false }
    }
    // Front to back: the panel belongs just before the target, also when the target went behind others.
    let ids = list.compactMap { $0[number] as? Int }
    if let at = ids.firstIndex(of: target), at == 0 || ids[at - 1] != panel.windowNumber { panel.order(.above, relativeTo: target) }
  }

  @objc func tick(_ link: CADisplayLink) {
    guard hand != nil else { return }
    hand!.advance(to: link.targetTimestamp)
    let p = hand!.position, scale = hand!.press.scale, down = CGFloat(hand!.press.amount)
    still {
      arrow.position = p
      arrow.transform = CATransform3DMakeScale(scale, scale, 1)  // the tip stays where it is
      // Pressed, it lies closer to the page.
      arrow.shadowRadius = 4 - 2.5 * down; arrow.shadowOffset = CGSize(width: 0, height: 2 - 1.4 * down)
    }
    if testing { fputs("\(link.targetTimestamp) \(p.x) \(p.y) \(scale)\n", stderr) }
    // There: sleep until the next event.
    if !hand!.moving { self.link?.invalidate(); self.link = nil }
  }

  func fade(to: Float, _ seconds: Double) {
    let a = CABasicAnimation(keyPath: "opacity")
    a.fromValue = arrow.presentation()?.opacity ?? arrow.opacity; a.toValue = to; a.duration = seconds
    still { arrow.opacity = to }; arrow.add(a, forKey: "fade")
  }

  func show() {
    showing += 1
    let turn = showing
    if arrow.opacity < 1 { fade(to: 1, 0.15) }
    DispatchQueue.main.asyncAfter(deadline: .now() + idleSeconds) { [self] in if turn == showing { hide() } }
  }

  func hide() {
    guard hand != nil else { return }
    showing += 1
    let turn = showing
    fade(to: 0, 0.3)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [self] in
      guard turn == showing else { return }  // called back meanwhile
      link?.invalidate(); link = nil; hand = nil
      follow()  // the line may stay
    }
  }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let cursor = Cursor()
for (center, name) in [(NSWorkspace.shared.notificationCenter, NSWorkspace.activeSpaceDidChangeNotification), (NotificationCenter.default, NSApplication.didChangeScreenParametersNotification)] {
  center.addObserver(forName: name, object: nil, queue: .main) { _ in cursor.changed() }
}
Thread.detachNewThread {
  while let line = readLine() {
    guard let q = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
    let act = q["act"] as? String ?? "move"
    DispatchQueue.main.async {
      if act == "hide" { cursor.hide(); cursor.hold(0); return }
      if act == "hold" { cursor.hold(q["window"] as? Int ?? 0); return }
      guard let x = q["x"] as? Double, let y = q["y"] as? Double else { return }
      cursor.add(CGPoint(x: x, y: y), window: q["window"] as? Int ?? 0, act: act)
    }
  }
  DispatchQueue.main.async { exit(0) }  // the helper is gone
}
app.run()
