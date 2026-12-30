// Tests of the cursor's movement, without a screen: swiftc native/cursor/Motion.swift native/cursor-tests/main.swift
import CoreGraphics
import Foundation

var failed = 0
func expect(_ ok: Bool, _ what: String) { if !ok { failed += 1; print("FAILED \(what)") } }
func far(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(b.x - a.x, b.y - a.y) }

let form = [(400, 250), (400, 310), (700, 370), (400, 430), (400, 490), (900, 560), (420, 620), (1000, 700), (300, 300), (800, 250)].map { CGPoint(x: $0.0, y: $0.1) }
struct Frame { let t: Double, at: CGPoint, scale: CGFloat }

func play(_ places: [CGPoint], gap: Double, click: Bool = true, hz: Double) -> (clicks: [CGPoint], frames: [Frame], rested: Bool) {
  var h = Hand(at: CGPoint(x: 900, y: 600)), waiting = places.enumerated().map { (Double($0.offset) * gap, $0.element) }, t = 0.0
  var clicks: [CGPoint] = [], frames: [Frame] = []
  while t < Double(places.count) * gap + 2 {
    while let e = waiting.first, e.0 <= t { h.go(e.1, click: click, at: e.0); waiting.removeFirst() }
    clicks += h.advance(to: t); frames.append(Frame(t: t, at: h.position, scale: h.press.scale)); t += 1 / hz
  }
  return (clicks, frames, !h.moving)
}

for hz in [60.0, 120.0] {
  for (name, places) in [("one click", [form[0]]), ("nearby", [CGPoint(x: 904, y: 603)]), ("six steps", Array(form[0..<6])), ("ten steps", form)] {
    for gap in [0.0, 0.015, 0.04, 0.12, 0.25, 0.7] {
      let run = play(places, gap: gap, hz: hz), what = "\(name), \(Int(gap * 1000)) ms apart, \(Int(hz)) Hz"
      expect(run.clicks.last == places.last && run.frames.last!.at == places.last, "\(what): the last place is clicked, and it stays there")
      expect(run.rested && run.frames.last!.scale == 1, "\(what): comes to rest at its own size")
      expect(run.frames.allSatisfy { $0.scale <= 1 && $0.scale >= CGFloat(1 - Press.depth) - 0.001 }, "\(what): never larger than it is")
      // Going down happens on the spot: whenever the arrow gets smaller, it is not moving.
      let early = zip(run.frames, run.frames.dropFirst()).filter { $1.scale < $0.scale - 0.001 && far($0.at, $1.at) > 0.5 && !places.contains($1.at) }
      expect(early.isEmpty, "\(what): is never pressed on the way, \(early.count) frames")
      for (n, p) in run.clicks.enumerated() where n == 0 || run.clicks[n - 1] != p {
        let stood = Double(run.frames.filter { $0.at == p }.count) / hz
        expect(stood > 0.08, "\(what): stops for its click, only \(stood)")
      }
      let rest = run.frames.last { $0.at != places.last! }!.t - Double(places.count - 1) * gap
      expect(rest < 1, "\(what): not far behind, \(rest)")
      if gap >= 0.7 { expect(run.clicks == places, "\(what): every place is clicked") }
      if hz == 60, places.count != 10 || gap < 0.2 { print("\(what): \(run.clicks.count) of \(places.count) clicked, there \(Int(rest * 1000)) ms after the last event") }
    }
  }
  expect(play([form[0]], gap: 0, click: false, hz: hz).clicks.isEmpty, "moving alone clicks nothing")
  expect(play([form[0], form[0], form[0]], gap: 0.5, hz: hz).clicks.count == 3, "clicks on one place each show")
}
print(failed == 0 ? "ok" : "\(failed) failed"); exit(failed == 0 ? 0 : 1)
