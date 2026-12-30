// How the cursor moves, as a hand does: go there, stop, click, go on. It never clicks on the way
// and never changes its mind half way. Only numbers here, to be tested without a screen. Times in seconds.
import CoreGraphics
import Foundation

struct Hand {
  /// How long it stands still for a click.
  static let stop = 0.13
  /// The agent is quicker than a hand. This many places wait at most; older ones are passed over.
  static let most = 2
  /// How much of its usual time it takes when it is behind.
  static let hurry = 0.65

  private struct Place { let point: CGPoint, click: Bool, time: Double }
  private enum State { case resting, going(Place, from: CGPoint, began: Double, lasts: Double), stopped(until: Double) }
  private var state = State.resting, waiting: [Place] = [], last: Place?, clock = 0.0
  private(set) var position: CGPoint, press = Press()

  init(at p: CGPoint) { position = p }
  var moving: Bool { if case .resting = state { return press.moving }; return true }

  mutating func go(_ p: CGPoint, click: Bool, at time: Double) {
    let place = Place(point: p, click: click, time: max(time, clock))
    // An element that will not be pressed is clicked instead, and then both are told. It is one click.
    if let last, last.click, click, place.time - last.time < 0.15, abs(p.x - last.point.x) < 2, abs(p.y - last.point.y) < 2 { return }
    last = place
    waiting.append(place)
    if waiting.count > Hand.most { waiting.removeFirst() }
  }

  /// Moves on to a time. Gives the places that were clicked meanwhile.
  @discardableResult mutating func advance(to time: Double) -> [CGPoint] {
    let time = max(time, clock)
    var clicked: [CGPoint] = []
    steps: while true {
      switch state {
      case .resting:
        guard let next = waiting.first, next.time <= time else { break steps }
        set(off: max(clock, next.time))
      case let .going(place, from, began, lasts):
        let end = began + lasts
        guard time >= end else { position = Hand.between(from, place.point, (time - began) / lasts); break steps }
        position = place.point; clock = end
        if place.click { press.click(at: end); clicked.append(position); state = .stopped(until: end + Hand.stop * (waiting.isEmpty ? 1 : 0.8)) } else { state = .stopped(until: end) }
      case let .stopped(until):
        guard time >= until else { break steps }
        clock = until; state = .resting
        if waiting.isEmpty { break steps }
        set(off: max(until, waiting[0].time))
      }
    }
    clock = time
    press.advance(to: time)
    return clicked
  }

  private mutating func set(off time: Double) {
    let next = waiting.removeFirst(), far = Double(hypot(next.point.x - position.x, next.point.y - position.y))
    let behind = time - next.time > 0.05
    state = .going(next, from: position, began: time, lasts: far < 1 ? 0 : (0.2 + 0.14 * min(1, far / 600)) * (behind ? Hand.hurry : 1))
  }

  /// Sets off at once, slows down for most of the way, and is exactly there at the end.
  private static func between(_ a: CGPoint, _ b: CGPoint, _ u: Double) -> CGPoint {
    func pulled(_ x: Double) -> Double { 1 - (1 + x) * exp(-x) }
    let s = CGFloat(pulled(6.5 * u) / pulled(6.5))
    return CGPoint(x: a.x + (b.x - a.x) * s, y: a.y + (b.y - a.y) * s)
  }
}

/// The arrow gives under a click: quickly down, softly back, never larger than it is.
struct Press {
  static let depth = 0.22, down = 60.0, up = 20.0, hold = 0.07

  private(set) var amount = 0.0  // 0 is at rest, 1 is all the way down
  private var speed = 0.0, clock = 0.0, until = -1.0
  var scale: CGFloat { CGFloat(1 - Press.depth * amount) }
  var moving: Bool { amount != 0 || speed != 0 || clock < until }

  mutating func click(at time: Double) {
    advance(to: time)
    until = clock + Press.hold
  }
  mutating func advance(to time: Double) {
    let time = max(time, clock)
    if clock < until { let end = min(time, until); spring(end - clock, to: 1, Press.down); clock = end }
    if clock < time { spring(time - clock, to: 0, Press.up); clock = time }
    if clock >= until, amount < 0.002, abs(speed) < 0.05 { amount = 0; speed = 0 }
  }
  private mutating func spring(_ passed: Double, to: Double, _ pull: Double) {
    let off = amount - to, k = speed + pull * off, left = exp(-pull * passed)
    amount = to + (off + k * passed) * left; speed = (speed - pull * k * passed) * left
  }
}
