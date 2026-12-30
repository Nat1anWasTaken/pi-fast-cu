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
func tidy(_ s: String, _ most: Int = 160) -> String {
  if s.isEmpty { return s }
  let one = s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
  return one.count > most ? one.prefix(most) + "…" : one
}

func items(from raws: [Raw], browser: Bool) -> [Item] {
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
    var label = tidy(r.title.isEmpty ? r.desc : r.title, 110)
    var item: Item?
    func make(_ kind: Kind, _ role: String, _ value: String = "") -> Item {
      Item(raw: i, role: role, label: label, value: value, kind: kind, enabled: r.enabled, web: r.web, place: place[i], parent: near[i], row: row[i], cell: cell[i], block: block[i], note: r.note)
    }
    switch r.role {
    case "AXStaticText":
      let named = r.title.isEmpty ? r.desc : r.title
      label = tidy(r.value.isEmpty ? named : r.value, 1200)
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
        var value = tidy(r.value, name == "textarea" ? 1200 : 300)
        if value == label { value = "" }
        // The scroll arrows and the like of native windows.
        if label.isEmpty, value.isEmpty, !r.web, name == "button" { continue }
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
func lines(_ all: [Item], toolbar: Bool = false) -> [Line] {
  var out: [Line] = [], n = 0
  let tabs = all.filter { $0.place == .tab && $0.role == "tab" }
  if !tabs.isEmpty {
    let some = tabs.count <= 14 ? tabs : Array(tabs.filter { $0.value == "1" } + tabs.suffix(12).filter { $0.value != "1" })
    let text = some.map { "[\($0.id)\($0.value == "1" ? "*" : "") \(tidy($0.label, 36))]" }.joined(separator: " ")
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
    if m - n >= 6 { heaped.append(Line(text: tidy(out[n..<m].map(\.text).joined(separator: " · "), 240), ids: [])); n = m } else { heaped.append(out[n]); n += 1 }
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

/// As much as is good to read at once. The rest is a `from` away.
func clip(_ l: [String], from start: Int = 0, budget: Int = 14000) -> String {
  var size = 0, end = start
  while end < l.count, size + l[end].count < budget || end == start { size += l[end].count + 1; end += 1 }
  let text = l[min(start, l.count)..<end].joined(separator: "\n")
  return end < l.count ? text + "\n(\(l.count - end) more lines: pass find, or from: \(end))" : text
}

/// The lines a pattern is found in; of long ones, the words around it.
func matching(_ all: [String], _ query: String) -> [String] {
  let re = try? NSRegularExpression(pattern: query, options: .caseInsensitive)
  func spans(_ l: String) -> [Range<String.Index>] {
    if let re { return re.matches(in: l, range: NSRange(l.startIndex..., in: l)).compactMap { Range($0.range, in: l) } }
    return l.range(of: query, options: .caseInsensitive).map { [$0] } ?? []
  }
  var seen = Set<String>()
  return all.compactMap { l in
    let found = spans(l)
    guard let first = found.first else { return nil }
    var out = l
    if l.count > 420 {
      var parts: [Range<String.Index>] = []
      for f in found.prefix(6) {
        let from = l.index(f.lowerBound, offsetBy: -130, limitedBy: l.startIndex) ?? l.startIndex, to = l.index(f.upperBound, offsetBy: 170, limitedBy: l.endIndex) ?? l.endIndex
        if let p = parts.last, p.upperBound >= from { parts[parts.count - 1] = p.lowerBound..<max(to, p.upperBound) } else { parts.append(from..<to) }
      }
      out = (first.lowerBound > l.startIndex && parts[0].lowerBound > l.startIndex ? "…" : "") + parts.map { String(l[$0]) }.joined(separator: " … ") + (parts.last!.upperBound < l.endIndex ? "…" : "")
    }
    return seen.insert(out).inserted ? out : nil
  }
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

/// The items a target means. Controls win over plain text of the same name.
func pick(_ query: String, in all: [Item], near: String? = nil) -> [Item] {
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
  if found.count > 1, let near, !near.isEmpty {
    let marks = all.enumerated().filter { rank($0.element.label, near) != nil }.map { ($0.offset, $0.element) }
    let where_ = Dictionary(all.enumerated().map { ($0.element.raw, $0.offset) }, uniquingKeysWith: { a, _ in a })
    let far = found.map { f in marks.map { (f.row >= 0 && f.row == $0.1.row ? 0 : 1000) + abs(where_[f.raw]! - $0.0) }.min() ?? Int.max }
    if let least = far.min(), least != Int.max { found = zip(found, far).filter { $0.1 == least }.map(\.0) }
  }
  return found
}
