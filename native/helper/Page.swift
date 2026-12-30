// What the agent gets to read: elements in, short lines out. No system calls, so it can be tested anywhere.
import Foundation

/// One accessibility element as the app reports it. Parents come before their children.
struct Raw {
  var role: String, title = "", desc = "", value = "", enabled = true
  var parent = -1
  var web = false
  var note = ""  // said by the reader, such as "412 rows, 18 on screen"
  var selected = false
}

enum Kind { case text, heading, control, image, container, row }
enum Place { case page, toolbar, tab }

/// An element worth telling about.
struct Item {
  var raw: Int, role: String, label: String, value: String
  var kind: Kind, enabled: Bool, web: Bool, place: Place
  var parent = -1  // the item around it
  var row = -1, cell = -1, block = -1  // raw indexes
  var note = ""
  var selected = false
  var id = 0
}

let controls: [String: String] = [
  "AXButton": "button", "AXLink": "link", "AXPopUpButton": "popup", "AXMenuButton": "popup", "AXCheckBox": "checkbox", "AXSwitch": "checkbox", "AXToggle": "checkbox",
  "AXRadioButton": "radio", "AXTextField": "field", "AXSearchField": "field", "AXSecureTextField": "field", "AXTextArea": "textarea", "AXComboBox": "combobox", "AXSlider": "slider",
  "AXIncrementor": "stepper", "AXDisclosureTriangle": "disclosure", "AXMenuItem": "menuitem", "AXMenuBarItem": "menuitem", "AXColorWell": "colorwell", "AXDateField": "datefield", "AXTimeField": "timefield", "AXTab": "tab",
]
let fields: Set<String> = ["field", "textarea", "combobox", "datefield", "timefield"]
/// Never worth a line, though what is in them may be.
let silent: Set<String> = ["AXScrollBar", "AXValueIndicator", "AXSplitter", "AXColumn", "AXListMarker", "AXRuler", "AXGrowArea", "AXMatte"]

func bare(_ s: String) -> String { String(s.filter { !$0.isWhitespace }) }
func tidy(_ s: String, _ most: Int = 160) -> String { shorten(s, most) }
func shorten(_ s: String, _ most: Int) -> String {
  if s.isEmpty { return s }
  let one = s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
  return one.count > most ? one.prefix(most) + "…" : one
}

/// Longer than this and a text is cut, with a … at its end. `uncut` leaves all as it is.
let labelMost = 110, valueMost = 300, textMost = 1200

func items(from raws: [Raw], browser: Bool, uncut: Bool = false) -> [Item] {
  func tidy(_ s: String, _ most: Int = 160) -> String { shorten(s, uncut ? Int.max : most) }
  var out: [Item] = []
  let n = raws.count
  var near = [Int](repeating: -1, count: n)  // the item around or at each raw
  var row = near, cell = near, block = near
  var place = [Place](repeating: .page, count: n)
  // Bold words and footnotes sit in groups of their own inside a paragraph. What has text of its own is one paragraph.
  var prose = [Bool](repeating: false, count: n)
  for r in raws where r.role == "AXStaticText" && r.parent >= 0 && !r.value.allSatisfy(\.isWhitespace) { prose[r.parent] = true }
  for i in 0..<n {
    let r = raws[i], p = r.parent
    if p >= 0 { near[i] = near[p]; row[i] = row[p]; cell[i] = cell[p]; block[i] = block[p]; place[i] = place[p] }
    if browser, !r.web {
      if r.role == "AXToolbar" { place[i] = .toolbar }
      if r.role == "AXTabGroup" { place[i] = .tab }
    }
    if r.role == "AXRow" { row[i] = i; cell[i] = -1 }
    if r.role == "AXCell" { cell[i] = i }
    if silent.contains(r.role) { continue }
    if p < 0 || r.role == "AXWebArea" { block[i] = i; continue }  // named in the header

    let around = near[i] >= 0 ? out[near[i]] : nil
    var label = tidy(r.title.isEmpty ? r.desc : r.title, labelMost)
    var item: Item?
    func make(_ kind: Kind, _ role: String, _ value: String = "") -> Item {
      Item(raw: i, role: role, label: label, value: value, kind: kind, enabled: r.enabled, web: r.web, place: place[i], parent: near[i], row: row[i], cell: cell[i], block: block[i], note: r.note)
    }
    switch r.role {
    case "AXStaticText":
      let named = r.title.isEmpty ? r.desc : r.title
      label = tidy(r.value.isEmpty ? named : r.value, textMost)
      if !r.web, !named.isEmpty, !label.isEmpty, tidy(named) != label { label = tidy(named) + ": " + label }  // "Last expression: 48 × 17"
      if label.isEmpty { continue }
      // A control or heading already says it, or the text just before does.
      if let around, around.kind != .container, around.kind != .row, around.label.contains(label) || label.contains(around.label) && !around.label.isEmpty || bare(around.label).contains(bare(label)) { continue }
      if let last = out.last, last.label == label, last.row == row[i], last.parent == near[i] || last.kind != .text { continue }
      item = make(.text, "text")
    case "AXHeading":
      if label.isEmpty { label = tidy(r.desc) }
      if label.isEmpty { continue }
      if let around, around.kind == .control, around.label.contains(label) { continue }
      item = make(.heading, "heading", r.value)
    case "AXRow":
      item = make(.row, "row")
    case "AXImage":
      if label.isEmpty { continue }
      if let around, around.kind == .control || around.kind == .heading { continue }
      item = make(.image, "image")
    default:
      if let name = controls[r.role] {
        var value = tidy(r.value, name == "textarea" ? textMost : valueMost)
        if value == label { value = "" }
        // The scroll arrows and the like of native windows.
        if label.isEmpty, value.isEmpty, !r.web, name == "button", !uncut { continue }
        if place[i] == .tab {
          if name != "radio" && name != "tab" { continue }
          if let cut = label.range(of: " - Memory usage - ") { label = String(label[..<cut.lowerBound]) }
          item = make(.control, "tab", value)
          // Tabs of a browser are told apart from each other, not nested.
        } else {
          item = make(.control, name, value)
        }
      } else if !label.isEmpty {
        // A named group, list or dialog: a caption for what follows.
        if let around, around.label == label { continue }
        if browser, !r.web, p == 0 { continue }  // the window's own name
        item = make(.container, String(r.role.dropFirst(2)).lowercased())
      } else {
        if r.role == "AXGroup" || r.role == "AXCell" || r.role == "AXList", !(prose[p] && r.web) { block[i] = i }
        if !r.note.isEmpty { item = make(.container, String(r.role.dropFirst(2)).lowercased()) }
      }
    }
    if var item {
      item.selected = r.selected
      near[i] = out.count
      if item.kind == .container || item.kind == .row { block[i] = i }
      out.append(item)
    }
  }
  return out
}

/// Names an element by what is around it, to know it again when the app has built it anew.
func signatures(_ items: [Item]) -> [String] {
  var rows: [Int: String] = [:]
  for i in items where i.row >= 0 && i.kind != .row { rows[i.row, default: ""] += i.label + "\u{1}" }
  var before = ""
  return items.map { i in
    let context = i.row >= 0 ? rows[i.row] ?? "" : before
    if i.kind != .control { before = i.label }
    return [i.role, i.label, context, i.parent >= 0 ? items[i.parent].label : ""].joined(separator: "\u{2}")
  }
}

struct Line: Equatable { var text: String; var ids: [Int] }

func line(for i: Item) -> String {
  switch i.kind {
  case .text: return i.label
  case .heading: return String(repeating: "#", count: max(1, min(4, Int(i.value) ?? 2))) + " " + i.label
  case .container: return (i.label.isEmpty ? i.role : i.label) + (i.note.isEmpty ? ":" : " (\(i.note)):")
  case .image, .row, .control: break
  }
  var s = "\(i.id) \(i.role)"
  var value = i.value
  if ["checkbox", "radio", "tab"].contains(i.role) {
    s += ["1", "true"].contains(value) ? " [x]" : value == "2" ? " [-]" : " [ ]"
    value = ""
  }
  if !i.label.isEmpty { s += " " + i.label }
  if !value.isEmpty { s += " = " + value }
  if i.selected { s += " (selected)" }
  if !i.enabled { s += " (disabled)" }
  return s
}

/// Joins words, with no gap before a comma or after a bracket.
func sentence(_ parts: [String]) -> String {
  var s = ""
  for p in parts {
    if let first = p.first, let last = s.last, !".,;:!?)]”’".contains(first), !"([“‘".contains(last) { s += " " }
    s += p
  }
  return s
}

/// The page as lines. Text and its links read as a paragraph, a table row is one line.
func lines(_ all: [Item], toolbar: Bool = false, uncut: Bool = false) -> [Line] {
  var out: [Line] = [], n = 0
  let tabs = all.filter { $0.place == .tab && $0.role == "tab" }
  if !tabs.isEmpty {
    let some = tabs.count <= 14 || uncut ? tabs : Array(tabs.filter { $0.value == "1" } + tabs.suffix(12).filter { $0.value != "1" })
    let text = some.map { "[\($0.id)\($0.value == "1" ? "*" : "") \(tidy($0.label, uncut ? Int.max : 36))]" }.joined(separator: " ")
    out.append(Line(text: "tabs: " + text + (some.count < tabs.count ? " and \(tabs.count - some.count) more" : ""), ids: some.map(\.id)))
  }
  let page = all.filter { $0.place == .page || (toolbar && $0.place == .toolbar) }
  while n < page.count {
    let i = page[n]
    if i.row >= 0 {
      var m = n
      while m < page.count, page[m].row == i.row { m += 1 }
      let inside = page[n..<m].filter { $0.kind != .row }
      let head = page[n..<m].first { $0.kind == .row }
      // A row that is one button, as in a sidebar.
      if let head, !head.web, inside.count == 1, inside[0].kind == .control {
        var only = inside[0]; only.selected = head.selected || only.selected
        out.append(Line(text: line(for: only), ids: [only.id])); n = m
        continue
      }
      var cells: [String] = [], last = Int.min
      for x in inside {
        let t = x.kind == .text || x.kind == .container ? x.label : x.kind == .heading ? x.label : "[" + line(for: x) + "]"
        if t.isEmpty { continue }
        if x.cell == last, !cells.isEmpty { cells[cells.count - 1] += " " + t } else { cells.append(t) }
        last = x.cell
      }
      if !cells.isEmpty {
        out.append(Line(text: (head.map { $0.web ? "" : "\($0.id) row\($0.selected ? " (selected)" : "")" + ": " } ?? "") + "| " + cells.joined(separator: " | "), ids: (head.map { [$0.id] } ?? []) + inside.filter { $0.kind == .control || $0.kind == .image }.map(\.id)))
      }
      n = m
      continue
    }
    var m = n
    while m < page.count, page[m].row < 0, page[m].block == i.block, page[m].kind == .text || page[m].role == "link" { m += 1 }
    if i.web, m - n > 1, page[n..<m].contains(where: { $0.kind == .text }) {
      let run = page[n..<m]
      out.append(Line(text: sentence(run.map { $0.kind == .text ? $0.label : "[\($0.id) \($0.label)]" }), ids: run.filter { $0.role == "link" }.map(\.id)))
      n = m
      continue
    }
    // "## Title" that is itself one link
    if i.kind == .heading, n + 1 < page.count, page[n + 1].role == "link", page[n + 1].label == i.label {
      var h = i; h.label = "[\(page[n + 1].id) \(i.label)]"
      out.append(Line(text: line(for: h), ids: [page[n + 1].id])); n += 2
      continue
    }
    out.append(Line(text: line(for: i), ids: i.kind == .control || i.kind == .image ? [i.id] : []))
    n += 1
  }
  // A heap of scraps, such as the days of a calendar or what Docs says to screen readers letter by letter.
  var heaped: [Line] = []
  n = 0
  while n < out.count {
    var m = n
    while m < out.count, out[m].ids.isEmpty, out[m].text.count <= 14, !out[m].text.hasSuffix(":"), !out[m].text.hasPrefix("#") { m += 1 }
    if m - n >= 6 { heaped.append(Line(text: tidy(out[n..<m].map(\.text).joined(separator: " · "), uncut ? Int.max : 240), ids: [])); n = m } else { heaped.append(out[n]); n += 1 }
  }
  out = heaped
  // A caption with nothing under it, twice the same, or said again by the line after it.
  var kept: [Line] = []
  for (k, l) in out.enumerated() {
    if l.ids.isEmpty, l.text.hasSuffix(":"), k + 1 >= out.count || out[k + 1].text.contains(l.text.dropLast()) { continue }
    if let p = kept.last, p.text == l.text { continue }
    kept.append(l)
  }
  return kept
}

func ranges(_ n: [Int]) -> String {
  var out: [String] = [], i = 0
  while i < n.count {
    var j = i
    while j + 1 < n.count && n[j + 1] == n[j] + 1 { j += 1 }
    out.append(i == j ? "\(n[i])" : "\(n[i])-\(n[j])"); i = j + 1
  }
  return out.joined(separator: ",")
}

/// Only what is new or different since `old`, or nil when that would be most of it anyway.
func changes(from old: [Line], to new: [Line]) -> String? {
  var had: [String: Int] = [:]
  for l in old { had[l.text, default: 0] += 1 }
  var fresh: [String] = []
  for l in new { if let c = had[l.text], c > 0 { had[l.text] = c - 1 } else { fresh.append(l.text) } }
  let alive = Set(new.flatMap(\.ids)), gone = Set(old.flatMap(\.ids)).subtracting(alive).sorted()
  if fresh.isEmpty && gone.isEmpty { return "no change" }
  let size = fresh.reduce(0) { $0 + $1.count }, whole = new.reduce(0) { $0 + $1.text.count }
  if fresh.count > 6, size * 10 > whole * 6 { return nil }
  if !gone.isEmpty { fresh.append("gone: " + ranges(gone)) }
  return fresh.joined(separator: "\n")
}

/// An answer that may be too long to give at once. The number at the end of a part gets the next one.
final class Answer {
  private(set) var lines: [String]
  private var seen: Set<String>
  private let more: (() -> (lines: [String], left: Int))?  // finds further lines, and says how many places are left to look
  private var left: Int
  /// What is worth looking at only when asked.
  struct Last { var what: String, look: () -> (lines: [String], left: Int) }
  private var last: Last?
  let budget: Int
  static var kept: [(ticket: Int, answer: Answer)] = []
  static var next = 0

  init(_ lines: [String], budget: Int = 14000, left: Int = 0, more: (() -> (lines: [String], left: Int))? = nil, last: Last? = nil) {
    self.last = last
    self.lines = lines; self.budget = budget; self.left = left; self.more = more; seen = Set(lines)
  }

  /// The part from a line on, and how to get the rest.
  func part(from start: Int = 0, ticket: Int? = nil, patience: Double = 2500) -> String {
    let began = ProcessInfo.processInfo.systemUptime * 1000
    var size = 0, end = start
    while true {
      if end >= lines.count {
        if end > start, size >= budget { break }
        var look = left > 0 ? more : nil
        // Someone goes on after all that was found: now is the time for the rest.
        if look == nil, end == start, let l = last { look = l.look; last = nil }
        guard let look, ProcessInfo.processInfo.systemUptime * 1000 - began < patience else { break }
        let found = look()
        left = found.left
        lines += found.lines.filter { seen.insert($0).inserted }
        continue
      }
      if end > start, size + lines[end].count >= budget { break }
      size += lines[end].count + 1; end += 1
    }
    let text = lines[min(start, lines.count)..<end].joined(separator: "\n"), rest = lines.count - end + left
    if rest == 0, last == nil { return text.isEmpty && start > 0 ? "nothing more" : text }
    let mine = ticket ?? { let t = Answer.next; Answer.next += 1_000_000; Answer.kept.append((t, self)); if Answer.kept.count > 12 { Answer.kept.removeFirst() }; return t }()
    if rest == 0, let last { return text + "\n(\(last.what): from: \(mine + end) does)" }
    return (text.isEmpty ? "" : text + "\n") + "(\(left > 0 ? "up to " : "")\(rest) more \(left > 0 ? "matches" : rest == 1 ? "line" : "lines"): call again with from: \(mine + end))"
  }

  static func goOn(from number: Int) -> String? {
    guard let k = kept.last(where: { number >= $0.ticket && number < $0.ticket + 1_000_000 }) else { return nil }
    return k.answer.part(from: number - k.ticket, ticket: k.ticket)
  }
}

/// The words of a search such as "Area|HDI", or nil when it is more of a pattern than that.
func plainWords(_ query: String) -> [String]? {
  if query.rangeOfCharacter(from: CharacterSet(charactersIn: "\\.[](){}*+?^$")) != nil { return nil }
  let words = query.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
  return words.isEmpty ? nil : words
}

/// The lines a pattern is found in; of long ones, the words around it.
func matching(_ all: [String], _ query: String, uncut: Bool = false) -> [String] {
  let found = matching(all, pattern: query, uncut: uncut)
  guard found.isEmpty, let words = plainWords(query) else { return found }
  // "km2" may be written "km 2", and a label may be broken over two lines.
  let loose = words.map { w in w.filter { !$0.isWhitespace }.map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "\\s*") }.joined(separator: "|")
  return matching(all, pattern: loose, uncut: uncut)
}
func matching(_ all: [String], pattern: String, uncut: Bool) -> [String] {
  let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive)
  func spans(_ l: String) -> [Range<String.Index>] {
    if let re { return re.matches(in: l, range: NSRange(l.startIndex..., in: l)).compactMap { Range($0.range, in: l) } }
    return l.range(of: pattern, options: .caseInsensitive).map { [$0] } ?? []
  }
  var order: [String] = [], count: [String: Int] = [:]
  for l in all {
    let found = spans(l)
    guard let first = found.first else { continue }
    var out = l
    if l.count > 420, !uncut {
      var parts: [Range<String.Index>] = []
      for f in found.prefix(6) {
        let from = l.index(f.lowerBound, offsetBy: -130, limitedBy: l.startIndex) ?? l.startIndex, to = l.index(f.upperBound, offsetBy: 170, limitedBy: l.endIndex) ?? l.endIndex
        if let p = parts.last, p.upperBound >= from { parts[parts.count - 1] = p.lowerBound..<max(to, p.upperBound) } else { parts.append(from..<to) }
      }
      out = (first.lowerBound > l.startIndex && parts[0].lowerBound > l.startIndex ? "…" : "") + parts.map { String(l[$0]) }.joined(separator: " … ") + (parts.last!.upperBound < l.endIndex ? "…" : "")
      if found.count > 6 { out += " (\(found.count - 6) more in this text)" }
    }
    if count[out] == nil { order.append(out) }
    count[out, default: 0] += 1
  }
  return order.map { count[$0]! > 1 ? "\($0) (\(count[$0]!) times)" : $0 }
}

/// How well a label answers to what was asked for. Lower is better.
func rank(_ label: String, _ query: String) -> Int? {
  let l = label.lowercased(), q = query.lowercased()
  if l == q { return 0 }
  // "Bold (⌘B)", "Save…"
  if l.hasPrefix(q) {
    let next = l[l.index(l.startIndex, offsetBy: q.count)...].first ?? " "
    return next.isLetter || next.isNumber ? 3 : 1
  }
  guard let r = l.range(of: q) else { return nil }
  let before = r.lowerBound == l.startIndex ? " " : l[l.index(before: r.lowerBound)], after = r.upperBound == l.endIndex ? " " : l[r.upperBound]
  return before.isLetter || after.isLetter ? 4 : 2
}

/// A target as an agent may write it: "#12", "12", "12 button Save", "button Save", "button:Save" or "Save".
func numbered(_ target: String) -> (id: Int, sure: Bool)? {
  let words = target.split(separator: " ", maxSplits: 2).map(String.init)
  guard let first = words.first else { return nil }
  if first.hasPrefix("#"), let n = Int(first.dropFirst()) { return (n, true) }
  guard let n = Int(first) else { return nil }
  if words.count == 1 { return (n, false) }
  return Set(controls.values).union(["row", "image"]).contains(words[1]) ? (n, true) : nil
}

/// Of several, the one in the row of a text, or closest to it. A caption comes before what it names, so that side wins a tie.
func closest(_ found: [Item], to near: String?, in all: [Item]) -> [Item] {
  guard found.count > 1, let near, !near.isEmpty else { return found }
  let marks = all.enumerated().filter { rank($0.element.label, near) != nil }.map { ($0.offset, $0.element) }
  let where_ = Dictionary(all.enumerated().map { ($0.element.raw, $0.offset) }, uniquingKeysWith: { a, _ in a })
  let far = found.map { f in marks.map { m in (f.row >= 0 && f.row == m.1.row ? 0 : 1000) * 2 + abs(where_[f.raw]! - m.0) * 2 + (where_[f.raw]! < m.0 ? 1 : 0) }.min() ?? Int.max }
  guard let least = far.min(), least != Int.max else { return found }
  return zip(found, far).filter { $0.1 == least }.map(\.0)
}

/// A control the way it is listed: "field Name = Ada", "popup = May", "radio [x] Female". What it holds may have changed since;
/// then its name is enough, if it has one.
func listed(_ query: String, in all: [Item]) -> [Item] {
  guard let gap = query.firstIndex(where: { $0 == " " || $0 == ":" }) else { return [] }
  let role = query[..<gap].lowercased(), same = all.filter { $0.role == role }
  var rest = query[query.index(after: gap)...].trimmingCharacters(in: .whitespaces)
  if same.isEmpty { return [] }
  if let box = rest.range(of: "^\\[[ x]\\] ?", options: .regularExpression) {
    rest.removeSubrange(box)
    return rest.isEmpty ? [] : same.filter { $0.label == rest }
  }
  guard let eq = rest.hasPrefix("= ") ? rest.startIndex..<rest.index(rest.startIndex, offsetBy: 2) : rest.range(of: " = ") else { return [] }
  let label = String(rest[..<eq.lowerBound]), value = String(rest[eq.upperBound...]), named = same.filter { $0.label == label }
  let exact = named.filter { $0.value == value }
  return exact.isEmpty && !label.isEmpty ? named : exact
}

/// The items a target means. Controls win over plain text of the same name.
func pick(_ query: String, in all: [Item], near: String? = nil) -> [Item] {
  if case let found = listed(query, in: all), !found.isEmpty { return closest(found, to: near, in: all) }
  var text = query, role: String?
  if let space = query.firstIndex(of: " "), Set(controls.values).contains(String(query[..<space]).lowercased()), !all.contains(where: { rank($0.label, query).map { $0 < 2 } ?? false }) {
    let r = query[..<space].lowercased()
    if all.contains(where: { $0.role == r }) { role = r; text = String(query[query.index(after: space)...]).trimmingCharacters(in: .whitespaces) }
  }
  if let colon = query.firstIndex(of: ":"), colon != query.startIndex, query[..<colon].allSatisfy(\.isLetter) {
    let r = query[..<colon].lowercased()
    if all.contains(where: { $0.role == r }) { role = r; text = String(query[query.index(after: colon)...]).trimmingCharacters(in: .whitespaces) }
  }
  // "textarea" alone: the one there is.
  if role == nil, all.contains(where: { $0.role == query.lowercased() }), !all.contains(where: { rank($0.label, query) != nil }) { role = query.lowercased(); text = "" }
  var best: [(Item, Int)] = []
  for i in all where role == nil || i.role == role {
    if text.isEmpty { best.append((i, 0)); continue }
    let byLabel = rank(i.label, text), byValue = i.kind == .control && !i.value.isEmpty ? rank(i.value, text).map { $0 + 1 } : nil
    guard let r = [byLabel, byValue].compactMap({ $0 }).min() else { continue }
    best.append((i, r * 4 + (i.kind == .control ? 0 : i.kind == .row || i.kind == .image ? 1 : 2) + (i.enabled ? 0 : 1)))
  }
  // An exact caption still loses to a control that merely starts with the words.
  func weight(_ e: (Item, Int)) -> Int { e.0.kind == .control || e.0.kind == .row ? e.1 : e.1 + 6 }
  guard let top = best.map(weight).min() else { return [] }
  var found = best.filter { weight($0) == top }.map(\.0)
  if found.contains(where: { $0.kind == .control }) { found = found.filter { $0.kind == .control } }
  return closest(found, to: near, in: all)
}
