// What the agent can do. Everything is given to the app itself: the user's pointer and focus stay where they are.
import ApplicationServices
import Cocoa

typealias Step = [String: Any]
/// Pages look things up while one types. What ends the typing comes after that, as from a person.
let submitPause = 90.0

extension App {
  // MARK: Pointer

  /// A point of the last screenshot, on the screen.
  func point(_ v: Any?, in f: CGRect) throws -> CGPoint {
    guard let a = v as? [Double], a.count == 2 else { throw Failure(message: "a point is [x, y] in the pixels of the last screenshot") }
    let p = CGPoint(x: f.minX + a[0] / scale, y: f.minY + a[1] / scale)
    guard f.contains(p) else { throw Failure(message: "[\(Int(a[0])), \(Int(a[1]))] is outside the window") }
    return p
  }
  func aim(_ e: CGEvent, _ p: CGPoint, _ w: (id: CGWindowID, frame: CGRect)) {
    e.location = p; setWindowLocation?(e, CGPoint(x: p.x - w.frame.minX, y: p.y - w.frame.minY))
    for field in [51, 91, 92] as [UInt32] { e.setIntegerValueField(CGEventField(rawValue: field)!, value: Int64(w.id)) }
  }
  func mouse(_ type: NSEvent.EventType, _ p: CGPoint, _ w: (id: CGWindowID, frame: CGRect), clicks: Int = 1, flags: NSEvent.ModifierFlags = []) {
    guard let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: p.x - w.frame.minX, y: w.frame.height - (p.y - w.frame.minY)), modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: Int(w.id), context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)?.cgEvent else { return }
    aim(e, p, w); e.postToPid(pid); pause(5); posted = now()
  }
  func click(at p: CGPoint, _ w: (id: CGWindowID, frame: CGRect), right: Bool = false, count: Int = 1, flags: NSEvent.ModifierFlags = []) {
    if !webs.isEmpty { wake() }
    Cursor.tell(p, w.id, "click")
    mouse(.mouseMoved, p, w)
    for n in 1...count { mouse(right ? .rightMouseDown : .leftMouseDown, p, w, clicks: n, flags: flags); mouse(right ? .rightMouseUp : .leftMouseUp, p, w, clicks: n, flags: flags) }
  }
  /// The middle of an element, brought into sight when it is not.
  func middle(_ i: Item, _ e: AXUIElement) throws -> (CGPoint, (id: CGWindowID, frame: CGRect)) {
    let w = try target()
    for turn in 0..<2 {
      if let f = frame(e) { let p = CGPoint(x: f.midX, y: f.midY); if w.frame.contains(p) { return (p, w) } }
      if turn == 0 { _ = act(e, "AXScrollToVisible"); pause(120) }
    }
    throw Failure(message: "out of sight and cannot be scrolled to: \(line(for: i))")
  }
  /// Where the step points: at a spot of the screenshot, or at an element.
  func spot(_ step: Step) throws -> (CGPoint, (id: CGWindowID, frame: CGRect)) {
    if step["at"] != nil { let w = try target(); return (try point(step["at"], in: w.frame), w) }
    let i = try find(step["on"], near: step["near"] as? String)
    return try middle(i, live(i))
  }

  func press(_ i: Item) throws {
    let e = try live(i)
    if !i.enabled {
      // A form may need a moment to see that it is complete.
      let until = now() + 1000
      while attribute(e, "AXEnabled") as? Bool == false { if now() > until { throw Failure(message: "it is disabled: \(line(for: i))") }; pause(25) }
    }
    Cursor.tell(e, "click")
    if fields.contains(i.role) { if set(e, "AXFocused", kCFBooleanTrue) { return } }
    var at: AXUIElement? = e
    for step in 0..<4 {
      guard let x = at else { break }
      let can = actions(x)
      if can.isEmpty, step == 0, attribute(x, "AXRole") == nil { throw Failure(message: "element \(i.id) is gone") }
      for name in ["AXPress", "AXPick", "AXOpen", "AXConfirm"] where can.contains(name) { if act(x, name) { return } }
      // Rows and cells of native lists are selected, not pressed.
      var settable = DarwinBoolean(false)
      if !i.web, AXUIElementIsAttributeSettable(x, "AXSelected" as CFString, &settable) == .success, settable.boolValue, set(x, "AXSelected", kCFBooleanTrue) { return }
      at = i.kind == .control ? nil : element(x, "AXParent")
    }
    let (p, w) = try middle(i, e)
    click(at: p, w)
  }

  // MARK: Keys

  func send(_ code: CGKeyCode, _ text: String? = nil, _ flags: CGEventFlags = []) {
    let source = CGEventSource(stateID: .privateState)
    for down in [true, false] {
      guard let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { continue }
      e.flags = flags
      if let text { let u = Array(text.utf16); e.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u) }
      e.postToPid(pid); pause(1)
    }
    posted = now()
  }
  func stroke(_ c: Character) {
    switch c {
    case "\n", "\r\n": send(36)
    case "\t": send(48)
    case " ": send(49, " ")
    default:
      let base = shifted[c] ?? Character(c.lowercased().prefix(1).description)
      send(keyCodes[String(base)] ?? 0, String(c), shifted[c] != nil || c.isUppercase ? .maskShift : [])
    }
  }
  var focused: AXUIElement? { element(root, "AXFocusedUIElement") }
  func isField(_ e: AXUIElement) -> Bool { ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"].contains(text(e, "AXRole")) }
  func inPage(_ e: AXUIElement) -> Bool {
    var at: AXUIElement? = e
    for _ in 0..<60 { guard let x = at else { return false }; if text(x, "AXRole") == "AXWebArea" { return true }; at = element(x, "AXParent") }
    return false
  }

  func type(_ words: String) throws {
    if !webs.isEmpty { wake() }
    moved()
    let e = focused, page = !webs.isEmpty && (e.map(inPage) ?? true)
    if let e, isField(e), !page, !words.contains("\t") {
      let before = text(e, "AXValue")
      if set(e, "AXSelectedText", words as CFString), text(e, "AXValue") != before { return }
    }
    // Long text goes in at once; what needs real keys (a grid, a form) has tabs or line ends in it.
    if page, words.count > 120, !words.contains("\t"), !words.contains("\n") { try paste(words, html: false); return }
    for (n, c) in words.enumerated() {
      if page, n == words.count - 1, c == "\n", n > 0 { pause(submitPause) }
      stroke(c)
    }
    guard let e, isField(e), !words.contains("\n"), !words.contains("\t") else { return }
    // The next step may be a press, which would overtake the keys: see them arrive. On a canvas they never show.
    if mute.contains(Key(element: e)) { return }
    let until = now() + 500, tail = String(words.suffix(12))
    while !text(e, "AXValue").contains(tail), now() < until { if text(e, "AXValue").isEmpty && now() > until - 250 { mute.insert(Key(element: e)); return }; pause(8) }
  }

  func fill(_ i: Item, _ words: String) throws {
    let e = try live(i)
    if !i.enabled { throw Failure(message: "it is disabled: \(line(for: i))") }
    Cursor.tell(e, "type")
    func holds() -> Bool {
      let v = text(e, "AXValue")
      return v == words || v.trimmingCharacters(in: .whitespacesAndNewlines) == words.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    if i.role == "slider" || i.role == "stepper", let n = Double(words), set(e, "AXValue", n as CFNumber) { return }
    // The page hears of this as if it had been typed. A text area may be a rich editor, which would not.
    if !i.web || i.role != "textarea" {
      _ = set(e, "AXFocused", kCFBooleanTrue)
      if set(e, "AXValue", words as CFString) {
        for _ in 0..<12 { if holds() { pause(i.web ? 12 : 0); if holds() { return } }; pause(6) }
      }
    }
    if !set(e, "AXFocused", kCFBooleanTrue) { try press(i) }
    pause(20)
    let length = text(e, "AXValue").utf16.count
    if length > 0 {
      var all = CFRange(location: 0, length: length)
      if let range = AXValueCreate(.cfRange, &all), set(e, "AXSelectedTextRange", range) {} else { try key("cmd+a") }
      pause(15)
    }
    if words.isEmpty { if length > 0 { send(51) } } else if i.web, words.count > 40 || words.contains("\n") { try paste(words, html: false) } else { for c in words { stroke(c) } }
    let until = now() + 900
    while !holds() {
      if now() > until { throw Failure(message: "the field did not take the text; it reads \"\(tidy(text(e, "AXValue")))\"") }
      pause(10)
    }
  }

  /// Sheets drops an arrow key that comes before it has drawn the last one, and a busy browser draws late. So the next
  /// key waits until the box for cell names shows the move. At the edge of the sheet there is none.
  func moved() {
    guard let from = leftCell else { return }
    leftCell = nil
    let until = posted + 150
    while selectedCells == from, now() < until { pause(3) }
    pause(posted + 16 - now())
  }
  func key(_ name: String) throws {
    guard let c = chord(name) else { throw Failure(message: "no key is called \(name)") }
    guard c.flags.contains(.maskCommand) else { if !webs.isEmpty { wake() }; moved(); if inSheet, (123...126).contains(c.code) { leftCell = selectedCells }; send(c.code, nil, c.flags); return }
    // Browsers hear the keys themselves: their pages have command keys of their own, and their menu brings them to the front.
    if !browser {
      if let item = shortcut(c), attribute(item, "AXEnabled") as? Bool == true, act(item, "AXPress") { return }
    }
    wake()
    send(c.code, nil, c.flags)
    // A browser asks the page first and does the key itself after that. A letter sent meanwhile would come before it.
    if !webs.isEmpty { pause(70) }
  }
  func shortcut(_ c: Chord) -> AXUIElement? {
    let shift = c.flags.contains(.maskShift) ? 1 : 0, mask = shift + (c.flags.contains(.maskAlternate) ? 2 : 0) + (c.flags.contains(.maskControl) ? 4 : 0)
    let wanted = "\(mask)\(c.key)"
    if shortcuts.isEmpty, let bar = element(root, "AXMenuBar") {
      let ask = ["AXMenuItemCmdChar", "AXMenuItemCmdModifiers", "AXChildren", "AXRole"] as CFArray
      // The first menu is Apple's: it acts on the whole Mac.
      var stack = Array(elements(bar, "AXChildren").dropFirst().reversed())
      while let e = stack.popLast() {
        guard let v = many(e, ask) else { continue }
        if v[3] as? String == "AXMenuItem", let char = (v[0] as? String)?.lowercased(), !char.isEmpty, let mods = v[1] as? Int, mods & 8 == 0 { shortcuts["\(mods)\(char)"] = shortcuts["\(mods)\(char)"] ?? e }
        if let kids = v[2] as? [AXUIElement] { stack.append(contentsOf: kids.reversed()) }
      }
    }
    return shortcuts[wanted]
  }

  func menu(_ path: String) throws {
    let parts = path.split(separator: ">").map { $0.trimmingCharacters(in: .whitespaces) }
    guard parts.count > 1 else { throw Failure(message: "name the item too, as in \"File > New\"") }
    // These take the user's focus, and the Apple menu acts on the whole Mac.
    if parts[0].lowercased() == "apple" || path.lowercased().contains("bring all to front") { throw Failure(message: "not allowed: it would take the user's focus") }
    guard var at = element(root, "AXMenuBar") else { throw Failure(message: "\(name) has no menu bar") }
    // A page may have a menu bar of its own, as Google Docs does.
    let tops = elements(at, "AXChildren").map { text($0, "AXTitle").lowercased() }
    if !webs.isEmpty, let own = shot.items.first(where: { $0.role == "menuitem" && $0.web && rank($0.label, parts[0]) == 0 }), browser || !tops.contains(parts[0].lowercased()) {
      try press(own)
      for part in parts.dropFirst() { pause(60); read(); try press(find(part)) }
      return
    }
    let bare = { (s: String) in s.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".… ")) }
    for part in parts {
      var level = elements(at, "AXChildren")
      if level.count == 1, text(level[0], "AXRole") == "AXMenu" { level = elements(level[0], "AXChildren") }
      let named = level.map { ($0, text($0, "AXTitle")) }.filter { !$0.1.isEmpty }
      guard let hit = named.first(where: { bare($0.1) == bare(part) }) else { throw Failure(message: "no menu item \"\(part)\"; there are: " + named.map(\.1).joined(separator: ", ")) }
      at = hit.0
    }
    if attribute(at, "AXEnabled") as? Bool == false { wake(); pause(40) }
    if attribute(at, "AXEnabled") as? Bool == false { throw Failure(message: "the menu item is disabled: \(path)") }
    if !act(at, "AXPress") { throw Failure(message: "the menu item did not respond: \(path)") }
  }

  // MARK: Clipboard

  func paste(_ words: String, html: Bool) throws {
    moved()
    pause(posted + 45 - now())
    let clip = Clipboard()
    clip.put(words, html: html)
    defer { clip.restore() }
    try key("cmd+v")
    if !clip.taken(within: 2500) { throw Failure(message: "the app did not take the paste; is the caret in something that can be typed in?") }
    posted = now()
  }
  func copy() throws -> String {
    moved()
    pause(posted + 45 - now())
    let clip = Clipboard(), count = clip.board.changeCount
    try key("cmd+c")
    let until = now() + 1500
    while clip.board.changeCount == count { if now() > until { throw Failure(message: "nothing was copied; is something selected?") }; pause(10) }
    pause(30)
    let words = clip.board.string(forType: .string) ?? ""
    clip.restore()
    // A whole sheet comes with all its empty cells.
    var rows = words.components(separatedBy: .newlines).map { $0.replacingOccurrences(of: "[\\t ]+$", with: "", options: .regularExpression) }
    while rows.last?.isEmpty == true { rows.removeLast() }
    return rows.joined(separator: "\n")
  }

  // MARK: Browser

  func tabs() -> [Key] { shot.items.filter { $0.role == "tab" }.compactMap { known[$0.id] }.map(Key.init) }
  func currentTab() -> Key? { shot.items.first { $0.role == "tab" && $0.value == "1" }.flatMap { known[$0.id] }.map(Key.init) }

  var inSheet: Bool { shot.url.contains("docs.google.com/spreadsheets") }
  /// The field that names the selected cells. Its caption is in the user's language, but always tells the shortcut.
  func findCellBox() -> AXUIElement? {
    guard let at = shot.items.firstIndex(where: { $0.kind != .control && $0.label.contains("⌘") && $0.label.hasSuffix("J)") }) else { return nil }
    return shot.items[at...].prefix(4).first { $0.role == "field" }.flatMap { known[$0.id] }
  }
  var selectedCells: String? {
    guard inSheet, let box = findCellBox(), case let v = text(box, "AXValue"), !v.isEmpty else { return nil }
    return v
  }
  /// Selects cells through that field. It types only once the field has the caret: anywhere else the words would end up in a cell.
  func select(_ place: String) throws {
    func until(_ most: Double, _ done: () -> Bool) -> Bool {
      let end = now() + most
      while !done() { if now() > end { return false }; pause(4) }
      return true
    }
    let box = findCellBox()
    func ready() -> Bool {
      guard let f = focused, text(f, "AXRole") == "AXTextField", inPage(f) else { return false }
      // The tab may have changed since the last reading, and with it the box.
      if let box, CFEqual(f, box) { return true }
      return text(f, "AXValue").range(of: "^[A-Za-z]{1,3}[0-9]*(:[A-Za-z]{1,3}[0-9]*)?$", options: .regularExpression) != nil
    }
    for turn in 0..<2 {
      let last = turn == 1
      if last { woken = false }
      wake()
      send(53)  // out of a cell that is being edited
      send(38, nil, .maskCommand)
      if !until(last ? 1000 : 500, ready) {
        if last { throw Failure(message: "the box for cell names did not take the keyboard, so \(place) was not selected. Nothing was typed") }
        continue
      }
      guard let field = focused else { if last { throw Failure(message: "the box for cell names lost the keyboard, so \(place) was not selected") }; continue }
      for c in place { stroke(c) }
      // A page without the focus says the box has the caret, and still types into the cell. Escape takes that back.
      if until(last ? 800 : 400, { text(field, "AXValue").caseInsensitiveCompare(place) == .orderedSame }) { break }
      let has = text(field, "AXValue")
      send(53)
      if last { throw Failure(message: "the box for cell names reads \"\(tidy(has))\" instead of \(place), so nothing was selected") }
    }
    send(36)
    _ = until(400) { !ready() }
    // When the active cell stays the same, Sheets starts to edit it with that very Return.
    send(53); pause(20)
  }

  func go(_ words: String, new: Bool, here: Bool) throws {
    guard browser else { throw Failure(message: "go is for browsers") }
    var place = words.trimmingCharacters(in: .whitespaces)
    if place.range(of: "^('[^']+'!|[^!:/ ]+!)?\\$?[A-Za-z]{1,3}\\$?[0-9]*(:\\$?[A-Za-z]{1,3}\\$?[0-9]*)?$", options: .regularExpression) != nil, place.contains(where: \.isNumber) || place.contains(":") {
      if !inSheet { read() }
      // The user may have turned to another tab. As an address it would only become a search.
      if !inSheet { throw Failure(message: "\(place) names cells, but the tab that is open is no Google Sheet: \(shot.title). Click the tab of the sheet first") }
      try select(place)
      return
    }
    if !place.contains(":"), !place.contains(" "), place.contains(".") { place = "https://" + place }
    read()
    let before = currentTab()
    guard let bar = address else { throw Failure(message: "no address bar found") }
    if attribute(root, "AXFrontmost") as? Bool == true { wake() }  // or Return goes to the page
    let from = webs.first.map(Key.init), url = shot.url
    Cursor.tell(bar, "type")
    _ = set(bar, "AXFocused", kCFBooleanTrue)
    guard set(bar, "AXValue", place as CFString) else { throw Failure(message: "the address bar did not take the address") }
    pause(25)
    let filled = text(bar, "AXValue")
    if filled != place, filled.hasPrefix(place) { send(117); pause(10) }  // completed to an address of the past
    if new || (!here && (ownTab == nil || ownTab != before)) {
      // Browsers come to the front with every tab they open in front. So: open it behind, then turn to it.
      let had = Set(tabs())
      wake()
      send(36, nil, .maskCommand)
      let until = now() + 4000
      var made: Key?
      while made == nil {
        pause(15); read(); try check()
        made = tabs().first { !had.contains($0) }
        if now() > until { throw Failure(message: "no new tab opened") }
      }
      _ = set(bar, "AXFocused", kCFBooleanTrue)
      send(53); pause(15)  // the tab left behind shows its own address again
      guard let made, act(made.element, "AXPress") else { throw Failure(message: "the new tab did not open") }
      ownTab = made
    } else { send(36) }
    debug("go sent")
    // The old page stays until the new one answers.
    let until = now() + 12000
    while true {
      let s = read(); try check()
      if !webs.isEmpty, webs.first.map(Key.init) != from || s.url != url, !s.url.isEmpty, !s.url.hasPrefix("chrome://newtab") || place.hasPrefix("chrome") { break }
      debug("go waiting, items \(s.items.count) url \(s.url.prefix(40))")
      if now() > until { throw Failure(message: "\(place) did not load") }
      pause(20)
    }
  }

  // MARK: Steps

  func run(_ step: Step) throws {
    defer { typed = step["do"] as? String == "type" }
    let what = step["do"] as? String ?? "", words = step["text"] as? String ?? "", near = step["near"] as? String
    let times = max(1, min(step["times"] as? Int ?? 1, 50)), patience = step["optional"] as? Bool ?? false ? 400.0 : 3000.0
    if what != "wait" { earlier = Set([shot.title] + shot.items.map { $0.label + $0.value }) }
    // A step that lacks something must not pass for done.
    let needs: [String: String] = ["key": "text, the key to press", "type": "text", "paste": "text", "menu": "text, such as \"File > New\"", "go": "text, the address", "pick": "text, the option", "window": "text, its title"]
    if words.isEmpty, let need = needs[what] { throw Failure(message: "\(what) needs \(need)") }
    if what == "set", step["text"] == nil { throw Failure(message: "set needs text (empty to clear the field)") }
    // Posted events wait in a queue that accessibility calls overtake. Let the app take them first.
    if !["key", "type", "wait"].contains(what) { pause(posted + 45 - now()) }
    switch what {
    case "click":
      if step["at"] != nil { let (p, w) = try spot(step); for _ in 0..<times { click(at: p, w) }; return }
      let i = try find(step["on"], near: near, timeout: patience)
      // A closed <select> holds the option it is on, and nothing else. Opened, its menu would lie over the user's screen.
      if i.web, i.role == "popup", !i.value.isEmpty, let e = try? live(i), case let kids = elements(e, "AXChildren"), kids.count == 1, text(kids[0], "AXRole") == "AXMenuItem" {
        throw Failure(message: "\(i.label) is a list of choices, now on \"\(i.value)\". Use pick, with the choice as text; there is no need to open it")
      }
      for n in 0..<times { if n > 0 { pause(20) }; try press(i) }
    case "doubleclick": let (p, w) = try spot(step); click(at: p, w, count: 2)
    case "rightclick":
      menuOpen = true
      if step["at"] == nil {
        let i = try find(step["on"], near: near, timeout: patience), e = try live(i)
        if !i.web, actions(e).contains("AXShowMenu") { Cursor.tell(e, "click"); if act(e, "AXShowMenu") { return } }
      }
      let (p, w) = try spot(step); click(at: p, w, right: true)
    case "drag":
      let w = try target(), a = try point(step["at"], in: w.frame), b = try point(step["to"], in: w.frame)
      Cursor.tell(a, w.id, "click"); mouse(.mouseMoved, a, w); mouse(.leftMouseDown, a, w)
      let n = max(6, min(30, Int(hypot(b.x - a.x, b.y - a.y) / 20)))
      for i in 1...n { let t = Double(i) / Double(n); mouse(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t), w) }
      mouse(.leftMouseUp, b, w); Cursor.tell(b, w.id, "drag")
    case "type", "paste":
      if step["at"] != nil { let (p, w) = try spot(step); click(at: p, w); pause(40) } else if step["on"] != nil { try press(find(step["on"], near: near, timeout: patience)); pause(20) }
      if what == "type" { try type(words) } else { try paste(words, html: step["html"] as? Bool ?? false) }
    case "set": try fill(find(step["on"], near: near, timeout: patience), words)
    case "pick": try choose(find(step["on"], near: near, timeout: patience), words)
    case "key":
      if !webs.isEmpty, typed { pause(posted + submitPause - now()) }
      for part in words.split(separator: " ") { for _ in 0..<times { try key(String(part)) } }
    case "menu": try menu(words)
    case "go": try go(words, new: step["new"] as? Bool ?? false, here: step["here"] as? Bool ?? false)
    case "wait":
      if words.isEmpty { pause(min(step["ms"] as? Double ?? 300, 5000)); return }
      var further: Search?, looked: Double?
      defer { further?.stop() }
      let start = now(), until = start + min(step["ms"] as? Double ?? 6000, 60000), gone = step["gone"] as? Bool ?? false
      while true {
        read(); try check()
        var seen = sees(words)
        // Off screen counts too. That takes longer, so it is looked at on the side.
        if !seen.there, shot.hidden > 0 || (shot.long && !gone && now() > until) {
          let due = looked.map { now() - $0 > 1500 } ?? (gone || now() - start > 250)
          if further == nil, due || now() > until { further = lookFurther(within: 3000) }
          if let w = gone || now() > until ? further?.wait() : further?.result { seen = (hides(words, in: w), true); further = nil; looked = now() } else if gone { seen = (true, false) }
        }
        // "Saved" may still be there from the last time. A new one is given a moment.
        if gone ? !seen.there : seen.there && (seen.new || now() - start > 1500) { return }
        if now() > until { throw Failure(message: "\"\(words)\" \(gone ? "is still there" : "did not appear")") }
        pause(20)
      }
    case "scroll":
      if words.isEmpty { let i = try find(step["on"], near: near, timeout: patience), e = try live(i); if !act(e, "AXScrollToVisible") { throw Failure(message: "cannot scroll to \(line(for: i))") }; return }
      let part = words.lowercased().split(separator: " "), way = String(part[0]), pages = part.count > 1 ? Double(part[1]) ?? 1 : 1
      guard ["up", "down", "left", "right"].contains(way) else { throw Failure(message: "scroll text is like \"down 2\"") }
      let w = try target(), page = webs.first.flatMap(frame).map { $0.intersection(w.frame) }
      let p = step["at"] != nil || step["on"] != nil ? try spot(step).0 : page.map { CGPoint(x: $0.midX, y: $0.midY) } ?? CGPoint(x: w.frame.midX, y: w.frame.midY)
      scroll(way, pages * 0.85 * Double(["left", "right"].contains(way) ? (page ?? w.frame).width : (page ?? w.frame).height), p, w)
    case "window":
      let all = elements(root, "AXWindows")
      guard let w = all.first(where: { text($0, "AXTitle").localizedCaseInsensitiveContains(words) }) else { throw Failure(message: "no window \"\(words)\"; there are: " + all.map { "\"" + tidy(text($0, "AXTitle"), 60) + "\"" }.joined(separator: ", ")) }
      chosen = w; shown = nil; read()
    default: throw Failure(message: "there is no step \"\(what)\"")
    }
  }

  func scroll(_ way: String, _ far: Double, _ p: CGPoint, _ w: (id: CGWindowID, frame: CGRect)) {
    Cursor.tell(p, w.id, "move")
    mouse(.mouseMoved, p, w)
    let sideways = way == "left" || way == "right", sign = way == "up" || way == "left" ? 1.0 : -1.0, parts = max(6, min(40, Int(far / 400)))
    for i in 0..<parts {
      let by = Int32(sign * far / Double(parts))
      guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: sideways ? 0 : by, wheel2: sideways ? by : 0, wheel3: 0) else { continue }
      // A gesture with a beginning and an end; browsers drop loose wheel events for a window in the background.
      e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
      e.setIntegerValueField(.scrollWheelEventScrollPhase, value: i == 0 ? 1 : i == parts - 1 ? 4 : 2)
      aim(e, p, w); e.postToPid(pid); pause(6)
    }
    posted = now()
  }

  /// Native menus of the app that are open now, which float above every window.
  func menusOnScreen() -> Int {
    (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []).filter { $0[kCGWindowOwnerPID as String] as? pid_t == pid && $0[kCGWindowLayer as String] as? Int == 101 }.count
  }

  /// An option of a menu: a <select>, a pop-up button, or whatever a page has made to look like one.
  func choose(_ i: Item, _ option: String) throws {
    let e = try live(i)
    func reads() -> Bool { rank(plain(attribute(e, "AXValue") ?? "" as CFString), option).map { $0 < 2 } ?? false || rank(text(e, "AXTitle"), option).map { $0 < 2 } ?? false }
    if reads() { return }
    Cursor.tell(e, "click")
    if i.web, i.role == "popup" {
      // A closed <select> picks by the letters typed, without opening its menu over the user's screen.
      _ = set(e, "AXFocused", kCFBooleanTrue); pause(20)
      let options = search(e, limit: 400)?.filter { ["AXMenuItem", "AXStaticText", "AXMenuItemRadio"].contains(text($0, "AXRole")) } ?? []
      if let hit = options.first(where: { rank(text($0, "AXTitle").isEmpty ? plain(attribute($0, "AXValue") ?? "" as CFString) : text($0, "AXTitle"), option) == 0 }), act(hit, "AXPress") {
        for _ in 0..<15 { if reads() { return }; pause(10) }
      }
      if !elements(e, "AXChildren").isEmpty || attribute(e, "AXHasPopup") == nil {
        for c in option { stroke(c) }
        for _ in 0..<20 { if reads() { return }; pause(10) }
      }
    }
    menuOpen = true
    // Whatever comes of it, no menu stays open over the user's screen.
    let menusBefore = menusOnScreen()
    defer { for _ in 0..<3 where menusOnScreen() > menusBefore { send(53); pause(60) } }
    guard act(e, "AXPress") else { throw Failure(message: "it does not open: \(line(for: i))") }
    let until = now() + 2500
    while true {
      pause(30)
      if let menu = elements(e, "AXChildren").first(where: { text($0, "AXRole") == "AXMenu" }) {
        let all = elements(menu, "AXChildren").map { ($0, text($0, "AXTitle").isEmpty ? text($0, "AXValue") : text($0, "AXTitle")) }
        if let hit = all.compactMap({ x in rank(x.1, option).map { (x.0, $0) } }).min(by: { $0.1 < $1.1 }) { _ = act(hit.0, "AXPress"); pause(40); return }
        if !all.isEmpty { throw Failure(message: "no option \"\(option)\"; there are: " + all.map(\.1).filter { !$0.isEmpty }.joined(separator: ", ")) }
      }
      read()
      let found = pick(option, in: shot.items.filter { $0.id != i.id })
      if found.count == 1 { try press(found[0]); return }
      if now() > until { throw Failure(message: found.isEmpty ? "no option \"\(option)\" came up" : "more than one \"\(option)\" came up") }
    }
  }
}
