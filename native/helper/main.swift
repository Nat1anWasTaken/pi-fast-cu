// fastcu: reads and drives Mac apps through the accessibility API, in the background.
//
// One JSON request per line on stdin, one answer per line on stdout:
//   {"id":1,"app":"Calculator","steps":[{"do":"click","on":"7"}]}
//   -> {"id":1,"ok":true,"text":"...","ms":41}
// Steps run in order and stop at the first that fails. The answer says what changed once the app is at rest.
//   {"op":"warm","app":"Calculator"}   reads ahead, says nothing
import ApplicationServices
import Cocoa

setbuf(stdout, nil)

// Secrets live here; an agent has no business in them.
let refused = ["com.apple.keychainaccess", "com.apple.passwords", "com.1password", "com.agilebits", "com.bitwarden", "com.lastpass", "com.dashlane", "org.keepassxc"]
func names(_ key: String) -> [String] { (environment[key] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty } }
let onlyApps = names("PI_FAST_CU_ALLOW"), noApps = names("PI_FAST_CU_BLOCK")

var apps: [pid_t: App] = [:]

func running(_ name: String) -> NSRunningApplication? {
  if name.hasPrefix("pid:"), let pid = pid_t(name.dropFirst(4)) { return NSRunningApplication(processIdentifier: pid) }
  let q = name.lowercased(), all = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy != .prohibited }
  func called(_ a: NSRunningApplication) -> [String] { [a.localizedName, a.bundleIdentifier, a.bundleURL?.deletingPathExtension().lastPathComponent].compactMap { $0?.lowercased() } }
  return all.first { called($0).contains(q) } ?? { let near = all.filter { $0.activationPolicy == .regular && called($0).contains { $0.contains(q) } }; return near.count == 1 ? near[0] : nil }()
}

func open(_ name: String, launch: Bool = true) throws -> App {
  var found = running(name)
  if found == nil, launch, !name.hasPrefix("pid:") {
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p.arguments = ["-g", name.contains(".") && !name.contains(" ") ? "-b" : "-a", name]
    p.standardError = FileHandle.nullDevice; try? p.run(); p.waitUntilExit()
    let until = now() + 8000
    while p.terminationStatus == 0, found == nil, now() < until { RunLoop.current.run(until: Date().addingTimeInterval(0.03)); found = running(name) }
  }
  guard let found else {
    let some = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName).sorted().joined(separator: ", ")
    throw Failure(message: "there is no app \"\(name)\". Running: \(some)")
  }
  let bundle = found.bundleIdentifier?.lowercased() ?? "", called = found.localizedName?.lowercased() ?? ""
  if refused.contains(where: { bundle.hasPrefix($0) }) { throw Failure(message: "\(name) holds secrets and is off limits") }
  if noApps.contains(called) || noApps.contains(bundle) || (!onlyApps.isEmpty && !onlyApps.contains(called) && !onlyApps.contains(bundle)) { throw Failure(message: "the user does not allow \(name)") }
  if let known = apps[found.processIdentifier] { return known }
  let app = App(found); apps[found.processIdentifier] = app
  focusGuard.watch(Set(apps.keys), for: 60000)
  app.stuck = !app.answers()
  if app.stuck { apps[found.processIdentifier] = nil; try app.check() }
  let until = now() + 4000
  while app.window() == nil, now() < until { pause(30) }
  // A browser needs a moment to build the tree of its page for the first time.
  if app.browser { let end = now() + 1500; while app.read().items.isEmpty || app.webs.isEmpty, now() < end { pause(40) } } else {
    // So does a page inside another app. Until then there is a big empty box where it will be.
    let end = now() + 1000
    app.read()
    while app.raws.count < 40, app.webs.isEmpty, app.hollow(), now() < end { pause(40); app.read() }
  }
  return app
}

/// Some apps come forward when used. When one does, and not by the user's own hand, what was in front gets the focus
/// back at once. Looks every few milliseconds, for as long as the agent is at work and a little longer.
final class FocusGuard {
  typealias Serial = (UInt32, UInt32)
  // NSRunningApplication's way needs the main thread, which is busy with the steps.
  private let bring = symbol("SetFrontProcessWithOptions", (@convention(c) (UnsafeRawPointer, UInt32) -> Int32).self)
  private let front = symbol("GetFrontProcess", (@convention(c) (UnsafeMutableRawPointer) -> Int32).self)
  private let pidOf = symbol("GetProcessPID", (@convention(c) (UnsafeRawPointer, UnsafeMutablePointer<pid_t>) -> Int32).self)
  private let lock = NSLock()
  private var users: Serial = (0, 0), usersPid: pid_t = 0, chose = -1e9, ours = Set<pid_t>(), until = 0.0

  private func inFront() -> (Serial, pid_t) {
    var serial: Serial = (0, 0), pid: pid_t = 0
    guard let front, let pidOf, front(&serial) == 0, pidOf(&serial, &pid) == 0 else { return (serial, 0) }
    return (serial, pid)
  }
  func watch(_ pids: Set<pid_t>, for ms: Double) { lock.lock(); ours = pids; until = now() + ms; lock.unlock() }
  func linger() { lock.lock(); let left = min(until - now(), 700); lock.unlock(); pause(left) }
  func start() {
    (users, usersPid) = inFront()
    Thread.detachNewThread { [self] in
      while true {
        lock.lock(); let on = now() < until, ours = ours; lock.unlock()
        // A click, cmd+tab, or Return in a launcher is the user turning to an app. Plain typing is not: that is when
        // a stolen focus hurts most.
        if on, CGEventSource.keyState(.hidSystemState, key: 36) || CGEventSource.keyState(.hidSystemState, key: 76) { chose = now() }
        let (serial, pid) = inFront()
        if pid != usersPid, pid != 0 {
          let idle = min(now() - chose, [CGEventType.leftMouseDown, .leftMouseUp, .flagsChanged].map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) * 1000 }.min() ?? 0)
          if on, ours.contains(pid), idle > 700, usersPid != 0, let bring {
            let r = bring(&users, 1)  // its front window only
            debug("pid \(pid) came to the front, user idle \(Int(idle)) ms: focus given back (\(r))")
            pause(12)
          } else { users = serial; usersPid = pid }
        }
        if getppid() == 1 { exit(0) }  // pi is gone; nobody wants the rest of the steps
        pause(on ? 4 : 60)
      }
    }
  }
}
let focusGuard = FocusGuard()

func handle(_ q: [String: Any]) -> [String: Any] {
  let began = now()
  guard AXIsProcessTrusted() else { return ["ok": false, "text": "Accessibility permission is missing. The user must turn it on for the app that runs pi (a terminal, say) in System Settings > Privacy & Security > Accessibility, then start pi again."] }
  focusGuard.watch(Set(apps.keys), for: 60000)
  defer { focusGuard.watch(Set(apps.keys), for: 1500) }
  var said: [String] = [], pictures: [String] = [], ok = true
  func answer() -> [String: Any] {
    var a: [String: Any] = ["ok": ok, "text": said.joined(separator: "\n"), "ms": Int(now() - began)]
    if !pictures.isEmpty { a["images"] = pictures }
    return a
  }
  do {
    // The next part of a long answer is there already.
    if let from = q["from"] as? Int, from > 0 {
      if let steps = q["steps"] as? [Step], !steps.isEmpty { throw Failure(message: "from goes on with an answer that was cut, and goes alone; the steps were not done") }
      guard let part = Answer.goOn(from: from) else { throw Failure(message: "there is no answer to go on with from \(from); from is the number at the end of one that was cut") }
      said.append(part)
      return answer()
    }
    guard let name = q["app"] as? String, !name.isEmpty else { throw Failure(message: "app is missing") }
    var app = try open(name)
    let steps = q["steps"] as? [Step] ?? [], find = q["find"] as? String
    var full = q["full"] as? Bool ?? false
    app.menuOpen = app.menuOpen && !steps.isEmpty
    // What was read ahead while the model wrote this call still holds.
    if steps.isEmpty || now() - app.shot.at > 1200 || app.shot.items.isEmpty { if steps.isEmpty && now() - app.shot.at < 120 && !app.shot.items.isEmpty {} else { app.read() } }
    try app.check()
    Cursor.hold(app.window())
    var before = app.shot, picture = steps.isEmpty ? nil : app.pixels(), last: String?, leaving: String?, resting = true
    func settle() {
      if resting { return }
      app.moved()
      let still = ["type", "set", "paste"].contains(last ?? "") ? typedQuiet : quiet
      // What was asked for is there: do not sit through the rest of an animation.
      app.rest(from: before, picture: picture, quiet: still, leaving: leaving, cap: last == "wait" ? 150 : restCap)
      before = app.shot; picture = app.pixels(); leaving = nil; resting = true
    }
    for (n, step) in steps.enumerated() {
      let what = step["do"] as? String ?? ""
      debug("step \(step)")
      do {
        if let other = step["app"] as? String, !other.isEmpty { settle(); app = try open(other); app.read(); Cursor.hold(app.window()); before = app.shot; picture = app.pixels() }
        switch what {
        case "read" where n == steps.count - 1 && (step["text"] ?? step["find"]) == nil:
          if step["full"] as? Bool ?? false { full = true }
          last = "look"; continue  // the answer says it anyway
        case "read":
          settle()
          let part = app.report(app.shot, whole: true, everything: step["full"] as? Bool ?? false, find: step["text"] as? String ?? step["find"] as? String)
          said.append(part)
        case "copy": said.append("copied\(app.selectedCells.map { " " + $0 } ?? ""):\n" + Answer(try app.copy().components(separatedBy: "\n")).part())
        case "shot": settle(); pictures.append(try app.screenshot()); said.append("(screenshot of \(app.name))")
        default:
          if what == "click", leaving == nil, let i = try? app.find(step["on"], near: step["near"] as? String, timeout: 0), i.role == "link", i.web, let e = try? app.live(i), let to = (attribute(e, "AXURL") as? URL)?.absoluteString, to.hasPrefix("http"), app.bare(to) != app.bare(app.shot.url) { leaving = app.shot.url }
          try app.run(step); resting = false
          if what == "window" { Cursor.hold(app.window()) }
          if what == "go" || what == "wait" || what == "window" { leaving = nil }
        }
        last = what
      } catch let f as Failure {
        if step["optional"] as? Bool ?? false { said.append("skipped step \(n + 1) (\(what)): " + (f.message.components(separatedBy: "\n").first ?? "")); continue }
        said.append((steps.count > 1 ? "step \(n + 1) of \(steps.count) (\(what)) failed: " : "failed: ") + f.message + (n > 0 ? "\nthe steps before it were done" : "") + (n + 1 < steps.count ? (n > 0 ? ", those after it were not" : "\nthe steps after it were not done") : ""))
        ok = false; break
      }
    }
    settle()
    try app.check()
    // Who ends on a read knows what they want.
    if ok, ["read", "copy", "shot"].contains(last ?? ""), find == nil, q["shot"] as? Bool != true { return answer() }
    if q["shot"] as? Bool ?? false { do { pictures.append(try app.screenshot()) } catch let f as Failure { said.append(f.message) } }
    var s = app.shot
    if s.loading || s.items.isEmpty, steps.isEmpty { s = app.rest(from: s, picture: nil) }
    said.append(app.report(s, everything: full, find: find))
  } catch { ok = false; said.append((error as? Failure)?.message ?? "\(error)") }
  return answer()
}

_ = Cursor.pipe
focusGuard.start()
defer {
  apps.values.forEach { $0.doze() }
  focusGuard.linger()  // an app may still be on its way to the front
}
while let line = readLine() {
  guard let q = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
  // Lets NSWorkspace notice apps that started or quit.
  RunLoop.current.run(until: Date().addingTimeInterval(0.001))
  if q["op"] as? String == "warm" {
    if AXIsProcessTrusted(), let name = q["app"] as? String, let r = running(name), let app = apps[r.processIdentifier], now() - app.shot.at > 300 { app.read() }
    continue
  }
  // The agent is done for now.
  if q["op"] as? String == "doze" { Cursor.hide(); apps.values.forEach { $0.doze() }; continue }
  var a = handle(q); a["id"] = q["id"]
  if let data = try? JSONSerialization.data(withJSONObject: a) { print(String(decoding: data, as: UTF8.self)) }
}
