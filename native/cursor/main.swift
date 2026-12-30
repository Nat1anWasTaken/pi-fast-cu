// cursor: draws the agent's own cursor. It is only a picture: it never touches the real pointer,
// takes no clicks, and never becomes active. Nothing waits for it.
//
// One line per event on stdin, in screen points from the top left of the main display:
//   {"x":100,"y":200,"window":123,"act":"click"}   act: move | click | drag | type
//   {"act":"hide"}
import Cocoa
import QuartzCore

struct Move { let to: CGPoint; let window: Int; let act: String }
let size: CGFloat = 60, tip = CGPoint(x: 18, y: 42)  // where the arrow points, in the panel, y up
let idleSeconds = 4.0

final class Panel: NSPanel {
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

final class Cursor: NSObject {
  let panel = Panel(contentRect: NSRect(x: 0, y: 0, width: size, height: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
  let arrow = CAShapeLayer(), ring = CAShapeLayer()
  var queue: [Move] = [], at: CGPoint?, from = CGPoint.zero, bend = CGPoint.zero, now: Move?
  var began = 0.0, lasts = 0.0, link: CADisplayLink?, lastUsed = 0.0

  override init() {
    super.init()
    panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
    panel.ignoresMouseEvents = true; panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
    panel.sharingType = ProcessInfo.processInfo.environment["CURSOR_TEST"] == nil ? .none : .readOnly  // left out of the agent's own screenshots
    panel.collectionBehavior = [.ignoresCycle, .transient, .fullScreenAuxiliary]
    panel.alphaValue = 0
    let view = NSView(frame: NSRect(x: 0, y: 0, width: size, height: size)); view.wantsLayer = true; panel.contentView = view
    let path = CGMutablePath()
    path.move(to: .zero); path.addLine(to: CGPoint(x: 5.5, y: -19)); path.addLine(to: CGPoint(x: 9.5, y: -11)); path.addLine(to: CGPoint(x: 18, y: -8.5)); path.closeSubpath()
    arrow.path = path; arrow.fillColor = NSColor(red: 0.20, green: 0.47, blue: 1, alpha: 1).cgColor
    arrow.strokeColor = NSColor.white.cgColor; arrow.lineWidth = 2; arrow.lineJoin = .round
    arrow.shadowOpacity = 0.35; arrow.shadowRadius = 3; arrow.shadowOffset = CGSize(width: 0, height: -1)
    arrow.position = tip
    ring.path = CGPath(ellipseIn: CGRect(x: -13, y: -13, width: 26, height: 26), transform: nil)
    ring.fillColor = NSColor(red: 0.20, green: 0.47, blue: 1, alpha: 0.35).cgColor; ring.position = tip; ring.opacity = 0
    view.layer!.addSublayer(ring); view.layer!.addSublayer(arrow)
  }

  func add(_ m: Move) {
    queue.append(m)
    // The agent is far quicker than an eye. Rather than trail behind it, drop the middle of a long queue.
    if queue.count > 6 { queue.removeSubrange(1..<(queue.count - 4)) }
    if link == nil {
      // A display link only runs for a window that is on screen.
      if at == nil { place(CGPoint(x: m.to.x + 90, y: m.to.y + 70)) }
      if m.window > 0 { panel.order(.above, relativeTo: m.window) } else { panel.orderFrontRegardless() }
      link = panel.contentView!.displayLink(target: self, selector: #selector(tick)); link!.add(to: .main, forMode: .common)
    }
  }

  func place(_ p: CGPoint) {
    at = p
    let height = NSScreen.screens.first?.frame.height ?? 0
    panel.setFrameOrigin(NSPoint(x: p.x - tip.x, y: height - p.y - tip.y))
  }

  func start(_ m: Move, _ t: Double) {
    now = m; began = t; lastUsed = t
    // Right above the target window, so what covers the window covers the cursor too.
    if m.window > 0 { panel.order(.above, relativeTo: m.window) }
    let here = at ?? CGPoint(x: m.to.x + 90, y: m.to.y + 70)
    from = here
    let dx = m.to.x - here.x, dy = m.to.y - here.y, far = hypot(dx, dy)
    bend = CGPoint(x: -dy * 0.12, y: dx * 0.12)
    // Quicker when more is waiting.
    lasts = far < 2 ? 0 : min(0.34, 0.12 + Double(far) / 2600) / Double(1 + queue.count)
    if panel.alphaValue < 1 { NSAnimationContext.runAnimationGroup { $0.duration = 0.12; panel.animator().alphaValue = 1 } }
  }

  @objc func tick() {
    let t = CACurrentMediaTime()
    guard let m = now else {
      if !queue.isEmpty { start(queue.removeFirst(), t); return }
      if t - lastUsed > idleSeconds { hide() }
      return
    }
    let raw = lasts > 0 ? min(1, (t - began) / lasts) : 1
    let e = CGFloat(1 - pow(1 - raw, 3)), arc = CGFloat(sin(Double.pi * Double(e)))
    place(CGPoint(x: from.x + (m.to.x - from.x) * e + bend.x * arc, y: from.y + (m.to.y - from.y) * e + bend.y * arc))
    if raw >= 1 {
      if m.act == "click" || m.act == "type" { pulse() }
      now = nil; lastUsed = t
    }
  }

  func pulse() {
    let grow = CABasicAnimation(keyPath: "transform.scale"); grow.fromValue = 0.3; grow.toValue = 1.3
    let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = 1; fade.toValue = 0
    let both = CAAnimationGroup(); both.animations = [grow, fade]; both.duration = 0.35
    ring.add(both, forKey: "pulse")
    let dip = CAKeyframeAnimation(keyPath: "transform.scale"); dip.values = [1, 0.82, 1]; dip.duration = 0.18
    arrow.add(dip, forKey: "dip")
  }

  func hide() {
    link?.invalidate(); link = nil; queue = []; now = nil
    NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; panel.animator().alphaValue = 0 }) { [self] in if link == nil { panel.orderOut(nil); at = nil } }
  }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let cursor = Cursor()
Thread.detachNewThread {
  while let line = readLine() {
    guard let q = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
    let act = q["act"] as? String ?? "move"
    DispatchQueue.main.async {
      if act == "hide" { cursor.hide(); return }
      guard let x = q["x"] as? Double, let y = q["y"] as? Double else { return }
      cursor.add(Move(to: CGPoint(x: x, y: y), window: q["window"] as? Int ?? 0, act: act))
    }
  }
  DispatchQueue.main.async { exit(0) }  // the helper is gone
}
app.run()
