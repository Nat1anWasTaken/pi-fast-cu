// cursor: draws the agent's own cursor. It is only a picture: it never touches the real pointer,
// takes no clicks, and never becomes active. Nothing waits for it.
//
// One line per event on stdin, in screen points from the top left of the main display:
//   {"x":100,"y":200,"window":123,"act":"click"}   act: move | click | drag | type
//   {"act":"hide"}
// The arrow goes there, stops and clicks, in its own time. In a quick run it passes over some places.
import Cocoa
import QuartzCore

let idleSeconds = 4.0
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

final class Cursor: NSObject {
  // As large as the screen and see-through. Only what is drawn on it moves, so the window itself never has to.
  let panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
  let arrow = CAShapeLayer(), root = CALayer()
  var hand: Hand?, link: CADisplayLink?, showing = 0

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
    root.addSublayer(arrow)
    retina()
  }

  func retina() { arrow.contentsScale = panel.screen?.backingScaleFactor ?? 2 }

  /// Puts the panel over the screen that holds a point.
  func cover(_ p: CGPoint) {
    let height = NSScreen.screens.first?.frame.height ?? 0
    guard let f = (NSScreen.screens.first { $0.frame.contains(NSPoint(x: p.x, y: height - p.y)) } ?? NSScreen.screens.first)?.frame, f != panel.frame else { return }
    panel.setFrame(f, display: false)
    // The layer counts as the screen does: points from the top left of the main display.
    still { root.frame = CGRect(origin: .zero, size: f.size); root.bounds.origin = CGPoint(x: f.minX, y: height - f.maxY) }
    retina()
  }

  func add(_ p: CGPoint, window: Int, act: String) {
    let t = CACurrentMediaTime()
    cover(p)
    // Right above the target window, so what covers the window covers the cursor too.
    if window > 0 { panel.order(.above, relativeTo: window) } else { panel.orderFrontRegardless() }
    if hand == nil { hand = Hand(at: CGPoint(x: p.x + 36, y: p.y + 28)) }
    hand!.go(p, click: act == "click" || act == "type", at: t)
    show()
    if link == nil {
      still { arrow.position = hand!.position }
      link = panel.contentView!.displayLink(target: self, selector: #selector(tick)); link!.add(to: .main, forMode: .common)
    }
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
      panel.orderOut(nil)
    }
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
      cursor.add(CGPoint(x: x, y: y), window: q["window"] as? Int ?? 0, act: act)
    }
  }
  DispatchQueue.main.async { exit(0) }  // the helper is gone
}
app.run()
