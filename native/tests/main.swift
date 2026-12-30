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


// Targets the way they are listed, and captions between two of a kind.
let order = withNumbers(page("""
AXTextField Name = Ada
AXTextField = 30 Dec 2026
AXPopUpButton = December
AXPopUpButton = 2026
AXRadioButton Female = 1
AXStaticText Select State
AXComboBox
AXStaticText Select City
AXComboBox
"""))
let boxes = order.filter { $0.role == "combobox" }.map(\.id)
same(pick("field = 30 Dec 2026", in: order).map(\.value), ["30 Dec 2026"], "a field without a name, as it is listed")
same(pick("popup = December", in: order).map(\.value), ["December"], "one of two without a name")
same(pick("field Name = Ada", in: order).map(\.label), ["Name"], "a field with a name, as it is listed")
same(pick("field Name = Bob", in: order).map(\.label), ["Name"], "also when it holds something else by now")
same(pick("field = 1 Jan 2020", in: order).count, 0, "but without a name what it holds must be right")
same(pick("radio [ ] Female", in: order).map(\.label), ["Female"], "a radio button, ticked since")
same(pick("combobox", in: order, near: "Select City").map(\.id), [boxes[1]], "a caption names what comes after it")
same(pick("combobox", in: order, near: "Select State").map(\.id), [boxes[0]], "the first one too")

same(target("#12")?.id, 12, "#12"); same(target("12 button Save")?.id, 12, "a whole line"); same(target("12 button Save")?.sure, true, "a whole line is sure")
same(target("12")?.sure, false, "a bare number may be a label"); same(target("12 Angry Men")?.id, nil, "a title that starts with a number")

// An element built anew is known again only by a mark that nothing else has.
let marks = signatures(table)
same(marks[2] == marks[5], false, "the same button in another row has another mark")

// Long text is cut to what matters.
let long = String(repeating: "word ", count: 300) + "the needle here " + String(repeating: "word ", count: 300)
let cut = matching([long, "short needle", "none"], "needle")
same(cut.count, 2, "matching lines"); same(cut[0].count < 420 && cut[0].contains("the needle here"), true, "the words around a match")
same(matching(["Area 377,975 km 2"], "km2"), ["Area 377,975 km 2"], "a gap in between does not hide a word")
same(matching(["km2 here", "km 2 there"], "km2"), ["km2 here"], "but what matches as it is written comes first")
same(matching(["Delete", "Delete", "Save"], "Delete"), ["Delete (2 times)"], "the same line twice is counted, not dropped")
same(matching([(1...9).map { "needle \($0) " + String(repeating: "word ", count: 90) }.joined()], "needle")[0].hasSuffix("(3 more in this text)"), true, "matches left out of a long text are counted")
same(matching([long], "needle", uncut: true)[0].count, long.count, "uncut is uncut")

// A cut answer says what is left, and every part can be had
let five = Answer((1...5).map { "line \($0)" }, budget: 14)
let first = five.part()
same(first, "line 1\nline 2\n(3 more lines: call again with from: 2)", "a long answer is cut and says how to go on")
same(Answer.goOn(from: 2), "line 3\nline 4\n(1 more line: call again with from: 4)", "the next part")
same(Answer.goOn(from: 4), "line 5", "the last part says nothing of more")
let other = Answer(["a", "b"], budget: 1).part()
same(other, "a\n(1 more line: call again with from: 1000001)", "a second answer has numbers of its own")
same(Answer.goOn(from: 1_000_001), "b", "and does not mix with the first"); same(Answer.goOn(from: 4), "line 5", "which is still there")
same(Answer.goOn(from: 77_000_000), nil, "a number that was never given")
var batches = [["x1", "x2"], [], ["x2", "x3"]]
let lazy = Answer([], budget: 6, left: 3) { batches.isEmpty ? ([], 0) : (batches.removeFirst(), batches.count) }
same(lazy.part(), "x1\nx2\n(up to 2 more matches: call again with from: 2000002)", "places not looked at yet are counted")
same(Answer.goOn(from: 2_000_002), "x3", "and looked at when wanted, without repeats")

let phrase = Answer(["one"], last: Answer.Last(what: "split places were not looked at", look: { (["two"], 0) }))
same(phrase.part(), "one\n(split places were not looked at: from: 3000001 does)", "what was not looked at is said")
same(Answer.goOn(from: 3_000_001), "two", "and looked at when asked"); same(Answer.goOn(from: 3_000_002), "nothing more", "to the end")

// Everything means everything
let essay = String(repeating: "word ", count: 400) + "the very end"
let texty = page("AXStaticText \(essay)\nAXButton \(String(repeating: "long ", count: 40))label")
same(lines(items(from: texty, browser: false)).map(\.text).allSatisfy { $0.hasSuffix("…") }, true, "a long text and a long label are cut, and show it")
let entire = lines(items(from: texty, browser: false, uncut: true), uncut: true).map(\.text)
same(entire[0].hasSuffix("the very end") && entire[1].hasSuffix("label"), true, "uncut they are whole")
same(lines(items(from: page("AXButton", web: false), browser: false)).count, 0, "a native button without a name is left out")
same(lines(items(from: page("AXButton", web: false), browser: false, uncut: true)).count, 1, "but not from everything")
same(plainWords("Area|HDI") ?? [], ["Area", "HDI"], "words"); same(plainWords("a.*b"), nil, "a pattern")
same(sentence(["a", "(", "b", ")", ",", "c"]), "a (b), c", "punctuation")

// Keys
same(chord("cmd+shift+t"), Chord(key: "t", code: 17, flags: [.maskCommand, .maskShift]), "cmd+shift+t")
same(chord("cmd++")?.key, "=", "cmd++"); same(chord("?")?.flags, .maskShift, "a shifted sign"); same(chord("hyper+x"), nil, "an unknown modifier"); same(chord("Return")?.code, 36, "names in any case")

print("\(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
