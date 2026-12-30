// Tests of what the agent reads and how its targets are understood. Run with ./test.sh
import Foundation

var failed = 0, passed = 0
func same<T: Equatable>(_ got: T, _ want: T, _ what: String, line: Int = #line) {
  if got == want { passed += 1; return }
  failed += 1
  print("FAILED \(what) (line \(line))\n  got:  \(got)\n  want: \(want)")
}

/// A page in short: indentation makes the tree. "AXLink Home", "AXTextField Name = Ada", "AXButton Save !" (disabled)
func page(_ text: String, web: Bool = true) -> [Raw] {
  var raws: [Raw] = [Raw(role: web ? "AXWebArea" : "AXWindow", title: "Window", web: web)], levels: [(Int, Int)] = [(-1, 0)]
  for l in text.split(separator: "\n") {
    let depth = l.prefix { $0 == " " }.count, words = l.trimmingCharacters(in: .whitespaces)
    let role = String(words.prefix { $0 != " " })
    var rest = words.dropFirst(role.count).trimmingCharacters(in: .whitespaces)
    var r = Raw(role: role, web: web)
    if rest.hasSuffix(" !") { r.enabled = false; rest.removeLast(2) }
    if rest == "*" || rest.hasSuffix(" *") { r.selected = true; rest = rest.dropLast(1).trimmingCharacters(in: .whitespaces) }
    if let eq = rest.range(of: "= ") { r.value = String(rest[eq.upperBound...]); rest = rest[..<eq.lowerBound].trimmingCharacters(in: .whitespaces) }
    if role == "AXStaticText" { r.value = rest } else { r.title = rest }
    while levels.last!.0 >= depth { levels.removeLast() }
    r.parent = levels.last!.1
    levels.append((depth, raws.count))
    raws.append(r)
  }
  return raws
}
func withNumbers(_ raws: [Raw], browser: Bool = false) -> [Item] {
  var list = items(from: raws, browser: browser)
  for i in list.indices { list[i].id = i + 1 }
  return list
}
func target(_ t: String) -> (id: Int, sure: Bool)? { numbered(t) }
func read(_ text: String, web: Bool = true, browser: Bool = false) -> [String] { lines(withNumbers(page(text, web: web), browser: browser)).map(\.text) }

// Text and links make one paragraph, also around bold words and footnotes, which sit in groups of their own.
same(read("""
AXGroup
  AXStaticText Taiwan, officially the
  AXGroup
    AXStaticText Republic of China
  AXStaticText , is in
  AXLink East Asia
    AXStaticText East Asia
  AXStaticText .
"""), ["Taiwan, officially the Republic of China, is in [4 East Asia]."], "a paragraph")

// Links of a list stay apart.
same(read("""
AXList
  AXGroup
    AXLink Home
  AXGroup
    AXLink About
"""), ["1 link Home", "2 link About"], "a list of links")

// A row is one line, a cell keeps together.
same(read("""
AXTable
  AXRow
    AXCell
      AXStaticText Invoice 42
    AXCell
      AXStaticText Paid
      AXButton Delete
"""), ["| Invoice 42 | Paid [4 button Delete]"], "a table row")

same(read("""
AXHeading Releases = 2
  AXLink Releases
    AXStaticText Releases
AXCheckBox Gift wrap = 1
AXTextField Name = Ada
AXButton Save !
"""), ["## [2 Releases]", "3 checkbox [x] Gift wrap", "4 field Name = Ada", "5 button Save (disabled)"], "controls and their state")

// What a control says is not said again by the text in it.
same(read("""
AXButton Save order
  AXStaticText Save order
AXStaticText Save order
"""), ["1 button Save order"], "no echo")

// A sidebar row that is one button is that button, and shows that it is selected.
same(read("""
AXOutline Sidebar
  AXRow
    AXCell
      AXButton Wi-Fi
  AXRow *
    AXCell
      AXButton General
""", web: false), ["Sidebar:", "3 button Wi-Fi", "5 button General (selected)"], "a sidebar")

// The toolbar of a browser is left out, its tabs are one line, the page is told.
let chrome = page("""
AXToolbar
  AXButton Reload
  AXTextField Address and search bar = pi.dev
AXTabGroup
  AXRadioButton Docs - Memory usage - 15 MB = 1
  AXRadioButton Mail = 0
AXButton Got it
""", web: false)
same(lines(withNumbers(chrome, browser: true)).map(\.text), ["tabs: [3* Docs] [4 Mail]", "5 button Got it"], "a browser window")
same(pick("Reload", in: withNumbers(chrome, browser: true)).map(\.label), ["Reload"], "the toolbar can still be used")

same(read((1...8).map { "AXGroup\n  AXStaticText \($0)" }.joined(separator: "\n")), ["1 · 2 · 3 · 4 · 5 · 6 · 7 · 8"], "a heap of scraps is one line")
same(read("AXMenuItem Sort range r\n  AXGroup\n    AXStaticText So\n    AXStaticText r t range"), ["1 menuitem Sort range r"], "an underlined letter does not repeat the item")

// Changes
let before = lines(withNumbers(page("AXHeading Order\nAXTextField Name\nAXButton Save\nAXStaticText Draft")))
let after = lines(withNumbers(page("AXHeading Order\nAXTextField Name = Ada\nAXButton Save\nAXStaticText Saved")))
same(changes(from: before, to: after), "2 field Name = Ada\nSaved", "only what changed")
same(changes(from: before, to: before), "no change", "nothing changed")
same(changes(from: before, to: Array(before.prefix(2))), "gone: 3", "what is gone")
same(changes(from: before, to: (1...20).map { Line(text: "other line \($0)", ids: []) }), nil, "all new is told whole")

// Targets
let form = withNumbers(page("""
AXStaticText Save
AXButton Save order
AXButton Save
AXHeading Storage
AXButton Storage Settings
AXCheckBox Bold (⌘B)
AXButton 10 to the X
"""))
same(pick("save", in: form).map(\.id), [3], "exact wins, and a control wins over text")
same(pick("Storage", in: form).map(\.id), [5], "a control wins over a caption")
same(pick("bold", in: form).map(\.id), [6], "a shortcut after the name does not matter")
same(pick("button:Save order", in: form).map(\.id), [2], "with its role")
same(pick("button Save order", in: form).map(\.id), [2], "as it is listed")
same(pick("nothing", in: form).count, 0, "no guess")
same(pick("checkbox", in: form).map(\.id), [6], "a role alone, when there is one of it")
let table = withNumbers(page("""
AXTable
  AXRow
    AXCell
      AXStaticText Invoice 41
    AXCell
      AXButton Delete
  AXRow
    AXCell
      AXStaticText Invoice 42
    AXCell
      AXButton Delete
"""))
same(pick("Delete", in: table).count, 2, "two of the same name are both returned")
same(pick("Delete", in: table, near: "Invoice 42").map(\.id), [6], "near picks the one in its row")

same(target("#12")?.id, 12, "#12"); same(target("12 button Save")?.id, 12, "a whole line"); same(target("12 button Save")?.sure, true, "a whole line is sure")
same(target("12")?.sure, false, "a bare number may be a label"); same(target("12 Angry Men")?.id, nil, "a title that starts with a number")

// An element built anew is known again only by a mark that nothing else has.
let marks = signatures(table)
same(marks[2] == marks[5], false, "the same button in another row has another mark")

// Long text is cut to what matters.
let long = String(repeating: "word ", count: 300) + "the needle here " + String(repeating: "word ", count: 300)
let cut = matching([long, "short needle", "none"], "needle")
same(cut.count, 2, "matching lines"); same(cut[0].count < 420 && cut[0].contains("the needle here"), true, "the words around a match")
same(clip((1...5).map { "line \($0)" }, budget: 14), "line 1\nline 2\n(3 more lines: pass find, or from: 2)", "a long answer is cut and says how to go on")
same(sentence(["a", "(", "b", ")", ",", "c"]), "a (b), c", "punctuation")

// Keys
same(chord("cmd+shift+t"), Chord(key: "t", code: 17, flags: [.maskCommand, .maskShift]), "cmd+shift+t")
same(chord("cmd++")?.key, "=", "cmd++"); same(chord("?")?.flags, .maskShift, "a shifted sign"); same(chord("hyper+x"), nil, "an unknown modifier"); same(chord("Return")?.code, 36, "names in any case")

print("\(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
