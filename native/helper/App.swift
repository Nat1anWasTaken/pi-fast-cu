// One app: reading its window, knowing its elements again, and telling when it has come to rest.
import ApplicationServices
import Cocoa

struct Snapshot {
  var items: [Item] = [], title = "", url = "", loading = false
  var long = false  // a page too long to read whole: this is what is on screen
  var cut = false
  var hidden = 0  // rows of long lists that are off screen
  var hash = 0, ms = 0.0, at = 0.0
}

let chromium = ["com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac", "org.chromium.Chromium", "com.vivaldi.Vivaldi", "company.thebrowser.", "com.operasoftware.Opera"]
let browsers = chromium + ["com.apple.Safari", "org.mozilla.", "app.zen-browser.zen", "com.kagi.kagimacOS"]
/// Told once, when it is of use, instead of in every prompt.
let tips: [(host: String, text: String)] = [
  ("docs.google.com/document", "tip: the text is not listed. Write all of it at once with one paste, html: true (h1-h3, p, b, ul, ol, table, a). Read it exactly with key cmd+a, then copy. Change words: key cmd+shift+h, set \"field Find\", set \"field Replace with\", click \"Replace all\", click \"Close\"; for more than that, key cmd+a and paste it anew. Name it: set \"field Rename\", then key return."),
  ("docs.google.com/spreadsheets", "tip: the cells are not listed. A gallery may cover a new sheet: click \"button:Close\" with optional first. go with text \"A1\" or \"B2:D9\" selects cells here, never arrow keys; every answer tells which are selected. Fill a table with go \"A1\", then one paste, tabs between columns, formulas too. Change single cells with go \"B9\", type \"new\\n\", go \"D15\", type and so on, all in one call. Read exactly with go \"A1:D9\", then copy. Undo: click \"button:Undo\". Sort, freeze and the like are quickest through menu, such as \"Data > Sort range\". Name it: set \"field Rename\", then key return."),
  ("docs.google.com/presentation", "tip: click a text box in a shot, then paste or type. Name it: set \"field Rename\", then key return."),
]

let nativeNames = ["AXRole", "AXTitle", "AXDescription", "AXValue", "AXEnabled", "AXChildren"] as CFArray
let webNames = ["AXRole", "AXTitle", "AXDescription", "AXValue", "AXEnabled", "AXParent"] as CFArray
let spareNames = ["AXPlaceholderValue", "AXHelp", "AXIdentifier"] as CFArray
let wholePage = 1500, mostNodes = 8000, manyRows = 60
// Reading everything, for those who ask: far more, but not for ever.
let everyNode = 60000, everyCap = 8000.0

// How long nothing may change before the app counts as at rest, and how long to wait for that.
let quiet = 70.0, typedQuiet = 200.0, nothing = 280.0, webNothing = 450.0, restCap = 900.0, loadCap = 10000.0

final class App {
  let pid: pid_t, name: String, bundle: String, root: AXUIElement, browser: Bool
  // From 101, so that the keys of a calculator are not taken for numbers of elements.
  var ids: [Key: Int] = [:], known: [Int: AXUIElement] = [:], next = 101, marks: [(id: Int, mark: String)] = []
  var webs: [AXUIElement] = [], address: AXUIElement?
  var shot = Snapshot()
  var shown: [Line]?, shownURL = "", shownTabs = "", tipped = Set<String>()
  var mute = Set<Key>()  // fields that never say what was typed into them
  var chosen: AXUIElement?  // a window the agent asked for
  var ownTab: Key?  // the browser tab the agent opened for itself
  var scale = 1.0  // screenshot pixels per point
  var posted = -1e9  // when keys or clicks were last put in the app's queue
  var shortcuts: [String: AXUIElement] = [:]
  var menuOpen = false, typed = false
  var earlier = Set<String>()  // what could be read before the last thing that was done
  var woken = false
  var leftCell: String?  // the cell an arrow key was just sent from
  var stuck = false  // it does not answer
  var raws: [Raw] = [], made: [AXUIElement] = []  // of the last reading

  init(_ running: NSRunningApplication) {
    pid = running.processIdentifier; name = running.localizedName ?? "?"; bundle = running.bundleIdentifier ?? ""
    let b = bundle
    browser = browsers.contains { b.hasPrefix($0) }
    root = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(root, 1.5)
    // Chromium and Electron build their tree only once asked. Browsers listen for the second one, which is not
    // set elsewhere: it changes how some apps move their windows.
    _ = set(root, "AXManualAccessibility", kCFBooleanTrue)
    if chromium.contains(where: { b.hasPrefix($0) }) { _ = set(root, "AXEnhancedUserInterface", kCFBooleanTrue) }
  }

  func window() -> AXUIElement? {
    if let chosen { if attribute(chosen, "AXRole") != nil { return chosen }; self.chosen = nil }
    return element(root, "AXFocusedWindow") ?? element(root, "AXMainWindow") ?? elements(root, "AXWindows").first
  }
  // MARK: Awake

  /// Tells the app, and nobody else, that it is active and its window has the keys. Many apps ignore command keys,
  /// Copy and Paste without that. The user's own focus is not touched: the system still has another app in front.
  /// An app in front may lack the keys too, while a launcher's bar has them. Its pages then get keys, but no focus events, and
  /// lose clicks. It takes the click below only if it has just become active, so it is told that it was not. Once in a run: a
  /// page may close its menus over it.
  func wake() {
    let front = attribute(root, "AXFrontmost") as? Bool == true
    if front, woken || webs.isEmpty { return }
    // The user may be typing in another window of the same browser.
    if front, let chosen, let theirs = element(root, "AXFocusedWindow"), !CFEqual(chosen, theirs) { return }
    guard let w = try? target() else { return }
    if front {
      tell(active: false, w.id)
      let until = now() + 150
      while attribute(root, "AXFrontmost") as? Bool == true, now() < until { pause(3) }
    }
    tell(active: true, w.id)
    // A window takes the keys when clicked. This click is addressed to it, but lies outside of it.
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      guard let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: -1, y: -1), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: Int(w.id), context: nil, eventNumber: 0, clickCount: 1, pressure: 1)?.cgEvent else { continue }
      setWindowLocation?(e, CGPoint(x: -1, y: -1))
      for field in [51, 91, 92] as [UInt32] { e.setIntegerValueField(CGEventField(rawValue: field)!, value: Int64(w.id)) }
      e.postToPid(pid); pause(2)
    }
    let until = now() + 300
    while attribute(root, "AXFrontmost") as? Bool != true, now() < until { pause(5) }
    pause(25)
    woken = true
    debug("woke \(name)")
  }
  func tell(active: Bool, _ window: CGWindowID) {
    NSEvent.otherEvent(with: .appKitDefined, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: Int(window), context: nil,
      subtype: active ? NSEvent.EventSubtype.applicationActivated.rawValue : NSEvent.EventSubtype.applicationDeactivated.rawValue, data1: 0, data2: 0)?.cgEvent?.postToPid(pid)
  }
  /// Back to how the system sees it. Not after every step: menus and lists close when their app goes to sleep.
  func doze() {
    guard woken else { return }
    woken = false
    if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { return }
    tell(active: false, (try? target())?.id ?? 0)
  }

  func target() throws -> (id: CGWindowID, frame: CGRect) {
    var id: CGWindowID = 0
    guard let w = window(), let f = frame(w), windowOf?(w, &id) == .success, id != 0 else { throw Failure(message: "\(name) has no window to point at") }
    return (id, f)
  }

  // MARK: Reading

  /// A hung app lets every question run into its time limit. Better to say so once.
  func answers() -> Bool {
    for _ in 0..<2 {
      var out: CFTypeRef?
      if AXUIElementCopyAttributeValue(root, "AXRole" as CFString, &out) != .cannotComplete { return true }
      if kill(pid, 0) != 0 { return false }
    }
    return false
  }
  func check() throws {
    if !stuck { return }
    throw Failure(message: kill(pid, 0) == 0 ? "\(name) is not responding: it is busy or has hung" : "\(name) has quit")
  }

  /// What a walk through the window brings back. It changes nothing in the app's record, so it can be made on the side.
  struct Walk {
    var s = Snapshot(), raws: [Raw] = [], made: [AXUIElement] = [], webs: [AXUIElement] = [], address: AXUIElement?
  }

  func walk(_ top: AXUIElement, menus: Bool = false, deep: Bool = false, within cap: Double = everyCap, unless stopped: () -> Bool = { false }) -> Walk {
    let began = now()
    var w = Walk()
    w.s.title = tidy(text(top, "AXTitle"))
    var stack: [(AXUIElement, Int, Bool, Bool)] = [(top, -1, false, false)]
    if menus { for e in elements(root, "AXChildren") where text(e, "AXRole") == "AXMenu" { stack.append((e, 0, false, false)) } }
    while let (e, parent, web, bar) = stack.popLast() {
      if w.raws.count >= (deep ? everyNode : mostNodes) || (deep && (now() - began > cap || stopped())) { w.s.cut = true; break }
      guard let v = many(e, nativeNames) else { continue }
      let role = v[0] as? String ?? "AXUnknown"
      if role == "AXWebArea", readPage(e, parent, deep ? began + cap : nil, &w) { continue }
      var raw = Raw(role: role, title: v[1] as? String ?? "", desc: v[2] as? String ?? "", value: plain(v[3]), enabled: v[4] as? Bool ?? true, parent: parent, web: web || role == "AXWebArea")
      name(&raw, e)
      var kids = v[5] as? [AXUIElement] ?? []
      if !deep, !raw.web, let few = onScreen(e, role, kids.count) { raw.note = "\(few.of), \(few.shown.count) on screen"; w.s.hidden += few.all - few.shown.count; kids = few.shown }
      if w.address == nil, bar, !raw.web, role == "AXTextField" || role == "AXComboBox" { w.address = e }
      w.raws.append(raw); w.made.append(e)
      let index = w.raws.count - 1, inBar = bar || (browser && role == "AXToolbar")
      for kid in kids.reversed() { stack.append((kid, index, raw.web, inBar)) }
    }
    for (k, r) in w.raws.enumerated() where !r.web && ["AXTable", "AXOutline", "AXList"].contains(r.role) {
      let on = Set(elements(w.made[k], r.role == "AXList" ? "AXSelectedChildren" : "AXSelectedRows").map(Key.init))
      if on.isEmpty { continue }
      for j in (k + 1)..<max(k + 1, w.raws.count) where w.raws[j].parent == k && on.contains(Key(element: w.made[j])) { w.raws[j].selected = true }
    }
    w.s.items = items(from: w.raws, browser: browser, uncut: deep)
    return w
  }

  @discardableResult
  func read() -> Snapshot {
    let began = now()
    stuck = !answers()
    var w = Walk()
    if !stuck, let top = window() { w = walk(top, menus: menuOpen) }
    identify(&w.s.items, w.made)
    var h = Hasher()
    h.combine(w.s.title); h.combine(w.s.url); h.combine(w.s.loading)
    for i in w.s.items { h.combine(i.id); h.combine(i.label); h.combine(i.value); h.combine(i.enabled); h.combine(i.selected) }
    w.s.hash = h.finalize(); w.s.at = now(); w.s.ms = w.s.at - began
    (shot, webs, address, raws, made) = (w.s, w.webs, w.address, w.raws, w.made)
    return w.s
  }

  /// All there is, also what is off screen, with no text cut short. What the agent has seen so far stays as it was.
  func everything(within cap: Double = everyCap) -> Snapshot {
    guard let top = window() else { return Snapshot() }
    return finished(walk(top, deep: true, within: cap))
  }
  func finished(_ w: Walk) -> Snapshot {
    var s = w.s
    identify(&s.items, w.made, passing: true)
    return s
  }

  /// The same on the side, while the screen goes on being watched.
  final class Search {
    private let lock = NSLock()
    private var found: Walk?, off = false
    let began = now()
    init(_ app: App, _ top: AXUIElement, within cap: Double) {
      let t = Thread { [self] in let w = app.walk(top, deep: true, within: cap, unless: { self.isOff }); lock.lock(); found = w; lock.unlock() }
      t.stackSize = 1 << 21; t.start()
    }
    private var isOff: Bool { lock.lock(); defer { lock.unlock() }; return off }
    /// Nobody waits for it any more; it leaves the app alone at once.
    func stop() { lock.lock(); off = true; lock.unlock() }
    var result: Walk? { lock.lock(); defer { lock.unlock() }; return found }
    func wait() -> Walk { while true { if let r = result { return r }; pause(5) } }
  }
  func lookFurther(within cap: Double) -> Search? { window().map { Search(self, $0, within: cap) } }

  /// The last reading again with every text whole, which asks the app nothing.
  func whole(_ s: Snapshot) -> [Item] {
    if !raws.contains(where: { $0.value.utf8.count > labelMost || $0.title.utf8.count > labelMost || $0.desc.utf8.count > labelMost }) { return s.items }
    var list = items(from: raws, browser: browser, uncut: true)
    identify(&list, made, passing: true)
    return list
  }

  /// Whether some big part of the window has nothing in it, as a page that is not built yet.
  func hollow() -> Bool {
    let parents = Set(raws.map(\.parent))
    return raws.indices.contains { k in ["AXGroup", "AXScrollArea", "AXUnknown"].contains(raws[k].role) && !parents.contains(k) && (frame(made[k]).map { $0.width > 200 && $0.height > 150 } ?? false) }
  }

  /// Long lists: the rows in sight. SwiftUI takes milliseconds for each element, and nobody wants 2,000 rows.
  func onScreen(_ e: AXUIElement, _ role: String, _ kids: Int) -> (shown: [AXUIElement], all: Int, of: String)? {
    if role == "AXTable" || role == "AXOutline" {
      var n: CFIndex = 0
      guard AXUIElementGetAttributeValueCount(e, "AXRows" as CFString, &n) == .success, n > manyRows else { return nil }
      let shown = elements(e, "AXVisibleRows")
      return shown.isEmpty || shown.count >= n ? nil : (shown, n, "\(n) rows")
    }
    if role == "AXList", kids > manyRows {
      let shown = elements(e, "AXVisibleChildren")
      return shown.isEmpty || shown.count >= kids ? nil : (shown, kids, "\(kids) entries")
    }
    return nil
  }

  func name(_ raw: inout Raw, _ e: AXUIElement) {
    // Asked only of controls that have no name yet: every attribute costs.
    guard raw.title.isEmpty, raw.desc.isEmpty, let kind = controls[raw.role], raw.value.isEmpty || fields.contains(kind) else { return }
    if !raw.web, kind == "button", ["AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton"].contains(text(e, "AXSubrole")) { raw.role = "AXSplitter"; return }
    raw.desc = many(e, spareNames)?.compactMap { $0 as? String }.first { !$0.isEmpty } ?? ""
  }

  func readPage(_ web: AXUIElement, _ parent: Int, _ deadline: Double?, _ w: inout Walk) -> Bool {
    let deep = deadline != nil, limit = deep ? everyNode : wholePage
    guard var found = search(web, limit: limit) else { return false }
    if !deep, found.count >= limit, let few = search(web, visible: true, limit: 3000) { found = few; w.s.long = true }
    let v = many(web, ["AXURL", "AXLoaded", "AXTitle"] as CFArray)
    let url = (v?[0] as? URL)?.absoluteString ?? ""
    if w.s.url.isEmpty { w.s.url = url }
    if v?[1] as? Bool == false || (found.isEmpty && !url.isEmpty && !url.hasPrefix("about:")) { w.s.loading = true }
    w.webs.append(web)
    w.raws.append(Raw(role: "AXWebArea", title: v?[2] as? String ?? "", parent: parent, web: true)); w.made.append(web)
    var at = [Key(element: web): w.raws.count - 1]
    let top = w.raws.count - 1
    if !append(found, &at, top, &w.raws, &w.made, until: deadline) || (deep && found.count >= limit) { w.s.cut = true }
    return true
  }
  @discardableResult
  func append(_ found: [AXUIElement], _ at: inout [Key: Int], _ top: Int, _ raws: inout [Raw], _ made: inout [AXUIElement], until deadline: Double? = nil) -> Bool {
    for (n, e) in found.enumerated() {
      if let deadline, n % 64 == 0, now() > deadline { return false }
      let key = Key(element: e)
      guard at[key] == nil, let v = many(e, webNames) else { continue }
      let up = CFGetTypeID(v[5]) == AXUIElementGetTypeID() ? at[Key(element: v[5] as! AXUIElement)] : nil
      var raw = Raw(role: v[0] as? String ?? "AXUnknown", title: v[1] as? String ?? "", desc: v[2] as? String ?? "", value: plain(v[3]), enabled: v[4] as? Bool ?? true, parent: up ?? top, web: true)
      name(&raw, e)
      at[key] = raws.count
      raws.append(raw); made.append(e)
    }
    return true
  }

  /// Gives each element its number: the one it had, or the one its lost twin had, or a new one.
  func identify(_ list: inout [Item], _ made: [AXUIElement], passing: Bool = false) {
    let keys = list.map { Key(element: made[$0.raw]) }, sign = signatures(list)
    if !passing {
      // SwiftUI and React build elements anew though nothing changed. Those that can only be meant keep their number.
      let still = Set(keys.compactMap { ids[$0] })
      var lost: [String: Int?] = [:], fresh: [String: Int] = [:]
      for m in marks where !still.contains(m.id) { lost[m.mark] = lost[m.mark] == nil ? m.id : .some(nil) }
      for (k, key) in keys.enumerated() where ids[key] == nil { fresh[sign[k], default: 0] += 1 }
      for (k, key) in keys.enumerated() where ids[key] == nil && fresh[sign[k]] == 1 { if let id = lost[sign[k]], let id { ids[key] = id } }
    }
    for k in list.indices {
      let id = ids[keys[k]] ?? { let n = next; next += 1; ids[keys[k]] = n; return n }()
      list[k].id = id; known[id] = keys[k].element
    }
    if !passing { marks = zip(list, sign).map { ($0.id, $1) } }
  }

  // MARK: Rest

  func pixels() -> Int? {
    var id: CGWindowID = 0
    guard let w = window(), windowOf?(w, &id) == .success, let image = Camera.take(id), let data = image.dataProvider?.data, let p = CFDataGetBytePtr(data) else { return nil }
    let words = CFDataGetLength(data) / 8
    return p.withMemoryRebound(to: UInt64.self, capacity: words) { q in
      var h: UInt64 = 1469598103934665603
      var i = 0
      while i < words { h = (h ^ q[i]) &* 1099511628211; i += 1 }
      return Int(truncatingIfNeeded: h)
    }
  }

  /// Waits until the app has done what the last step made it do. Slow apps are watched by their picture, which
  /// costs 8 ms a look, and read once at the end.
  @discardableResult
  func rest(from before: Snapshot, picture: Int?, quiet still: Double = quiet, leaving url: String? = nil, cap: Double = restCap) -> Snapshot {
    if stuck { return shot }
    let start = now(), slow = before.ms > 90 && picture != nil && url == nil
    var since = start, moved = false
    if slow {
      var last = picture
      while true {
        let p = pixels(), t = now()
        if p != last { last = p; since = t; moved = true }
        if t - start > cap || (t - since >= max(still, 100) && (moved || t - start >= nothing)) { break }
        pause(16)
      }
      let s = read()
      if !s.loading { return s }
    }
    var last = 0, lastPicture = picture
    let none = webs.isEmpty ? nothing : webNothing
    while true {
      let s = read(), t = now()
      if stuck { return s }
      if s.hash != last { last = s.hash; since = t }
      if s.hash != before.hash { moved = true }
      // On a canvas nothing changes but the picture.
      if !moved, picture != nil { let p = pixels(); if p != lastPicture { lastPicture = p; moved = true; since = t } }
      debug("rest \(Int(t - start)) items \(s.items.count) loading \(s.loading) moved \(moved)")
      let left = url == nil || s.url != url || t - start > 1800
      // Some pages never finish. One that has stood still for a while can be read.
      if s.loading, left, moved, s.items.count > 25, t - since > 500 { return s }
      if t - start > (s.loading || !left ? max(cap, loadCap) : cap) { return s }
      if !s.loading, left, t - since >= still, moved || t - start >= none { return s }
      pause(10)
    }
  }

  // MARK: Telling

  /// `whole`: all of what was read and not only what changed. `everything`: also what is off screen, left out or cut short.
  func report(_ s: Snapshot, whole: Bool = false, everything all: Bool = false, find query: String?) -> String {
    var head = name + ": " + (browser && !webs.isEmpty ? tidy(text(webs[0], "AXTitle")) : s.title)
    if !s.url.isEmpty { head += " " + (s.url.count > 140 && !all ? s.url.prefix(140) + "…" : s.url) }
    if s.loading { head += " (still loading)" }
    if let cells = selectedCells { head += " (selected: \(cells))" }
    if let query, !query.isEmpty { return head + "\n" + looked(for: query, s, everything: all) }
    let new = lines(s.items), sameURL = bare(s.url) == bare(shownURL), partial = s.long || s.hidden > 0
    defer { shown = new; shownURL = s.url }
    if let focus = element(root, "AXFocusedUIElement"), let id = ids[Key(element: focus)], s.items.contains(where: { $0.id == id && fields.contains($0.role) }) { head += " (typing goes to \(id))" }
    if all {
      let deep = partial || s.cut ? everything() : nil
      if deep?.cut ?? false { head += " (cut: there is more than could be read in \(Int(everyCap / 1000)) s; find a part of it, or scroll)" }
      return head + "\n" + Answer(lines(deep?.items ?? self.whole(s), toolbar: true, uncut: true).map(\.text)).part()
    }
    // What is left out is said, always.
    if s.cut { head += " (cut: too many elements; full reads on)" }
    if !whole, sameURL, let old = shown, let what = changes(from: old, to: new) {
      if partial { head += " (only what is on screen)" }
      return head + (what == "no change" ? "\nno change" : "\nchanged:\n" + Answer(what.components(separatedBy: "\n")).part())
    }
    for tip in tips where s.url.contains(tip.host) && tipped.insert(tip.host).inserted { head += "\n(\(tip.text))" }
    if s.long {
      head += "\n(a long page, this is the part on screen; find searches all of it, full reads all of it)"
      if !sameURL || shown == nil, let web = webs.first, let all = search(web, ["AXHeadingSearchKey"], limit: 60) {
        let names = all.map { tidy(text($0, "AXTitle").isEmpty ? text($0, "AXDescription") : text($0, "AXTitle"), 40) }.filter { !$0.isEmpty }
        if names.count > 3 { head += "\nsections: " + tidy(names.joined(separator: " · "), 700) }
      }
    }
    if s.hidden > 0 { head += "\n(of long lists only the rows on screen; find and labels reach the others, full lists all)" }
    // The tabs are told again only when they have changed.
    let tabs = new.first { $0.text.hasPrefix("tabs: ") }?.text ?? "", same = !tabs.isEmpty && tabs == shownTabs
    shownTabs = tabs
    var out: [String] = []
    if s.items.contains(where: { $0.place == .toolbar }) { out.append("the browser's toolbar") }
    if same { out.append("the tabs, which are as before") }
    let unnamed = raws.filter { $0.role == "AXButton" && !$0.web && $0.title.isEmpty && $0.desc.isEmpty && $0.value.isEmpty }.count
    if unnamed > 0 { out.append("\(unnamed) button\(unnamed == 1 ? "" : "s") without a name") }
    if !out.isEmpty { head += "\n(not listed: \(out.joined(separator: ", ")); full lists them)" }
    return head + "\n" + Answer((same ? new.filter { $0.text != tabs } : new).map(\.text)).part()
  }
  func bare(_ url: String) -> String { String(url.prefix { $0 != "#" }) }

  func looked(for query: String, _ s: Snapshot, everything all: Bool) -> String {
    let words = plainWords(query)
    // A page too long to read whole is asked for the words itself.
    if s.long, !all, let words {
      let answers = words.map { w in (w, places(of: w)) }
      if words.count == 1, let a = answers[0].1 { return a.part() }
      if answers.contains(where: { $0.1 != nil }) {
        let deep = answers.contains { $0.1 == nil } ? lines(everything().items, toolbar: true, uncut: true).map(\.text) : []
        // Each word gets its share, so that a common one does not crowd out the rest.
        return answers.map { w, a in
          if let a { return "\(w):\n" + a.part() }
          let found = matching(deep, w)
          return "\(w):\n" + (found.isEmpty ? "nothing on the whole page" : Answer(found, budget: max(1500, 7000 / words.count)).part())
        }.joined(separator: "\n")
      }
    }
    if !all, !s.long {
      let found = matching(lines(self.whole(s), toolbar: true, uncut: true).map(\.text), query)
      if !found.isEmpty { return Answer(found, budget: 7000).part() + (s.hidden > 0 ? "\n(\(s.hidden) rows off screen were not searched; full searches them too)" : "") }
      if s.hidden == 0, !s.cut { return "nothing matches \(query)" }
    }
    // Before "nothing" is said, or when all is asked for, all is searched.
    let deep = s.long || s.hidden > 0 || s.cut ? everything() : nil
    let found = matching(lines(deep?.items ?? self.whole(s), toolbar: true, uncut: true).map(\.text), query, uncut: all)
    let bounds = deep?.cut ?? false ? " in as much as could be read in \(Int(everyCap / 1000)) s, which is not all" : s.long ? " on the whole page" : s.hidden > 0 ? ", off screen rows included" : ""
    return found.isEmpty ? "nothing matches \(query)" + bounds : Answer(found, budget: all ? 14000 : 7000).part() + (deep?.cut ?? false ? "\n(searched\(bounds))" : "")
  }

  /// Where some words are on a long page, looked up as far as they are wanted. nil when they are nowhere.
  func places(of words: String, budget: Int = 7000) -> Answer? {
    var left = webs.flatMap { search($0, text: words, limit: 5000) ?? [] }[...]
    func some() -> (lines: [String], left: Int) {
      let batch = Array(left.prefix(40)); left = left.dropFirst(40)
      return (around(batch, words), left.count)
    }
    // The page knows each piece of text by itself, and bold or a link splits a phrase. So look for its rarest word,
    // and for all of it in the line around that. This takes longer: at once only when there is nothing else to tell.
    let parts: [Substring] = words.split(separator: " ")
    func split() -> (lines: [String], left: Int) {
      if left.isEmpty {
        var rarest: [AXUIElement]?
        for p in parts {
          let hits = webs.flatMap { search($0, text: String(p), limit: 5000) ?? [] }
          if hits.count < rarest?.count ?? Int.max { rarest = hits }
        }
        left = (rarest ?? [])[...]
      }
      return some()
    }
    let first = some().lines
    if !first.isEmpty {
      var last: Answer.Last?
      if parts.count > 1 { last = Answer.Last(what: "places where bold or a link splits these words were not looked at", look: split) }
      return Answer(first, budget: budget, left: left.count, more: some, last: last)
    }
    guard parts.count > 1 else { return nil }
    var lines: [String] = []
    let began = now()
    repeat { lines = split().lines } while lines.isEmpty && !left.isEmpty && now() - began < 1500
    return lines.isEmpty ? nil : Answer(lines, budget: budget, left: left.count, more: some)
  }

  /// The lines that hold these elements: the paragraph or the table row around each.
  func around(_ found: [AXUIElement], _ query: String) -> [String] {
    var under = Set<Int>()  // rows shown for the caption above them
    var raws = [Raw(role: "AXWebArea", web: true)], made: [AXUIElement] = [root], at: [Key: Int] = [:]
    for e in found {
      var top = e
      for _ in 0..<5 {
        guard let up = element(top, "AXParent"), let role = attribute(up, "AXRole") as? String, role != "AXWebArea" else { break }
        let own = attribute(top, "AXRole") as? String ?? ""
        if own == "AXRow" || (own == "AXGroup" && element(up, "AXParent").map { attribute($0, "AXRole") as? String } != "AXRow" && role != "AXRow" && role != "AXCell") { break }
        top = up
      }
      if at[Key(element: top)] != nil { continue }
      var stack = [(top, 0)], n = 0
      // "Area" alone in its row says little: what it is about comes in the rows below.
      if text(top, "AXRole") == "AXRow", elements(top, "AXChildren").count == 1, let table = element(top, "AXParent") {
        let rows = elements(table, "AXChildren")
        if let k = rows.firstIndex(where: { CFEqual($0, top) }) { for r in rows[(k + 1)...].prefix(3) { if at[Key(element: r)] != nil || elements(r, "AXChildren").count == 1 { break }; stack.insert((r, -2), at: 0) } }
      }
      while let (x, from) = stack.popLast(), n < 400 {
        let parent = max(from, 0)
        if from == -2 { under.insert(raws.count) }
        n += 1
        if at[Key(element: x)] != nil { continue }
        guard let v = many(x, nativeNames) else { continue }
        var raw = Raw(role: v[0] as? String ?? "", title: v[1] as? String ?? "", desc: v[2] as? String ?? "", value: plain(v[3]), enabled: v[4] as? Bool ?? true, parent: parent, web: true)
        name(&raw, x)
        at[Key(element: x)] = raws.count
        raws.append(raw); made.append(x)
        for kid in (v[5] as? [AXUIElement] ?? []).reversed() { stack.append((kid, raws.count - 1)) }
      }
    }
    var list = items(from: raws, browser: false, uncut: true)
    identify(&list, made, passing: true)
    // A row brought along is told in the same line as its caption.
    let extra = Set(list.filter { $0.row >= 0 && under.contains($0.row) }.map(\.id))
    var out: [String] = []
    for l in lines(list, uncut: true) {
      if !out.isEmpty, l.ids.contains(where: extra.contains) || under.contains(where: { u in list.contains { $0.row == u && $0.kind == .text && l.text.contains($0.label) } }) && l.text.hasPrefix("|") && matching([l.text], query).isEmpty { out[out.count - 1] += " " + l.text } else { out.append(l.text) }
    }
    return matching(out, query)
  }

  // MARK: Finding

  func live(_ i: Item) throws -> AXUIElement {
    guard let e = known[i.id] else { throw Failure(message: "element \(i.id) is gone") }
    return e
  }

  /// A label, or "#12". Labels are waited for, so a step may name what the step before it will bring up.
  func find(_ target: Any?, near: String? = nil, timeout: Double = 3000) throws -> Item {
    if let n = target as? Int { return try number(n) }
    guard let s = (target as? String)?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { throw Failure(message: "the step needs on: a label or #id") }
    let start = now()
    var further: Search?, looked = false, outside: [Item] = []  // the rows off screen
    defer { further?.stop() }
    let meant = numbered(s)
    if let meant, meant.sure { return try number(meant.id) }
    if shot.items.isEmpty || start - shot.at > 1500 { read() }
    if let n = meant?.id, known[n] != nil {
      // On a calculator, "7" may be a label and a number.
      let labelled = shot.items.filter { $0.label == s && $0.kind == .control && $0.id != n }
      if labelled.isEmpty { return try number(n) }
      if let other = shot.items.first(where: { $0.id == n }) { throw Failure(message: "\(s) may mean \"\(line(for: other))\" or \"\(line(for: labelled[0]))\"; say #\(n) or #\(labelled[0].id)") }
    }
    while true {
      var found = pick(s, in: shot.items, near: near)
      if found.isEmpty, shot.long { found = beyond(s, near) }
      // Not on screen. What a step brings up shows within a moment; after that, look through the rest of the lists.
      if found.isEmpty, !looked, shot.hidden > 0, timeout > 0 {
        if further == nil, now() - start > 60 { further = lookFurther(within: 3000) }
        // An optional step has little time, and does not wait for it.
        if let w = now() - start > timeout && timeout > 1000 ? further?.wait() : further?.result { outside = pick(s, in: finished(w).items, near: near); looked = true }
      }
      let away = found.isEmpty && !outside.isEmpty
      if away { found = outside }
      // Only a caption has that name so far. The control it announces may still be on its way.
      let early = !away && !found.isEmpty && found.allSatisfy { [.text, .heading, .container].contains($0.kind) } && now() - start < min(timeout, 500)
      if found.count == 1, !early { return found[0] }
      if found.count > 1, !early {
        throw Failure(message: "\"\(s)\" could be any of these; say which by #id, or with near:\n" + found.prefix(8).map { line(for: $0) + (context(of: $0).map { "   in: \($0)" } ?? "") }.joined(separator: "\n") + (found.count > 8 ? "\nand \(found.count - 8) more" : ""))
      }
      if now() - start > timeout { throw Failure(message: "nothing is named \"\(s)\"" + (shot.long ? " anywhere on the page" : shot.hidden > 0 ? ", " + (looked ? "off screen rows included" : "as far as the rows off screen could be searched in time") : "")) }
      // Both ask the same app. A look in between is enough while the search is on.
      pause(further != nil && !looked ? max(1, min(60, timeout - (now() - start))) : 15); read(); try check()
    }
  }
  func number(_ n: Int) throws -> Item {
    if let i = shot.items.first(where: { $0.id == n }) { return i }
    guard let e = known[n], let v = many(e, nativeNames), let role = v[0] as? String else { throw Failure(message: "element \(n) is gone") }
    let label = tidy((v[1] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? v[2] as? String ?? "")
    return Item(raw: 0, role: controls[role] ?? "element", label: label, value: tidy(plain(v[3])), kind: .control, enabled: v[4] as? Bool ?? true, web: !webs.isEmpty, place: .page, id: n)
  }
  func beyond(_ s: String, _ near: String?) -> [Item] {
    let words = s.firstIndex(of: ":").map { String(s[s.index(after: $0)...]) } ?? s
    var raws = [Raw(role: "AXWebArea", web: true)], made: [AXUIElement] = [root], at: [Key: Int] = [:]
    append(webs.flatMap { search($0, text: words, limit: 400) ?? [] }, &at, 0, &raws, &made)
    var list = items(from: raws, browser: false)
    identify(&list, made, passing: true)
    return pick(s, in: list, near: near)
  }
  func context(of i: Item) -> String? {
    if i.row >= 0 { return tidy(shot.items.filter { $0.row == i.row && $0.kind == .text }.map(\.label).joined(separator: " | "), 80) }
    guard let at = shot.items.firstIndex(where: { $0.id == i.id }) else { return nil }
    return shot.items[..<at].last { $0.kind != .control }.map { tidy($0.label, 80) }
  }
  /// Whether one of the words shows, and whether it did not before the last thing that was done.
  func sees(_ words: String) -> (there: Bool, new: Bool) {
    let any = words.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    let found = [shot.title].filter { t in any.contains { t.localizedCaseInsensitiveContains($0) } }
      // Not what is typed in a field: that is what one has just put there oneself.
      + shot.items.filter { i in any.contains { i.label.localizedCaseInsensitiveContains($0) || (!fields.contains(i.role) && i.value.localizedCaseInsensitiveContains($0)) } }.map { $0.label + $0.value }
    if !found.isEmpty { return (true, found.contains { !earlier.contains($0) }) }
    // Words that a page has split over several elements, as bold ones.
    if any.contains(where: { $0.contains(" ") }), lines(shot.items).contains(where: { l in any.contains { l.text.localizedCaseInsensitiveContains($0) } }) { return (true, true) }
    return (shot.long && any.contains { w in webs.contains { !(search($0, text: w, limit: 1) ?? []).isEmpty } }, true)
  }

  /// The same for all there is, off screen too.
  func hides(_ words: String, in w: Walk) -> Bool {
    let any = words.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    return lines(w.s.items.filter { !fields.contains($0.role) }, uncut: true).contains { l in any.contains { l.text.localizedCaseInsensitiveContains($0) } }
  }

  // MARK: Pictures

  func screenshot() throws -> String {
    let (id, area) = try target()
    guard let image = Camera.take(id, patience: 1500) ?? (Camera.asleep ? nil : Camera.ask(id)), image.width > 1 else {
      if Camera.asleep { throw Failure(message: "the display is asleep, so there are no screenshots now. Reading and every step but those with at still work") }
      throw Failure(message: CGPreflightScreenCaptureAccess() ? "no picture of the window" : "Screenshots need Screen Recording permission for the app that runs pi (System Settings > Privacy & Security).")
    }
    scale = min(1, 1440 / max(area.width, area.height))
    let w = Int(area.width * scale), h = Int(area.height * scale)
    guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Failure(message: "no picture of the window") }
    c.interpolationQuality = .high; c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    guard let small = c.makeImage(), let jpeg = NSBitmapImageRep(cgImage: small).representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else { throw Failure(message: "no picture of the window") }
    return jpeg.base64EncodedString()
  }
}
