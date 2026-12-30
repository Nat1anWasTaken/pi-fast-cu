// A small Mac app for the tests: everything the helper can do, done to something of our own.
import Cocoa

final class Board: NSView {
  var said: (String) -> Void = { _ in }
  var drags = 0
  override var acceptsFirstResponder: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func draw(_ r: NSRect) { NSColor.systemTeal.setFill(); bounds.fill() }
  func at(_ e: NSEvent) -> String { let p = convert(e.locationInWindow, from: nil); return "\(Int(p.x)),\(Int(bounds.height - p.y))" }
  override func mouseDown(with e: NSEvent) { drags = 0; said("down \(at(e)) x\(e.clickCount)") }
  override func mouseDragged(with e: NSEvent) { drags += 1 }
  override func mouseUp(with e: NSEvent) { if drags > 0 { said("dragged to \(at(e))") } }
  override func rightMouseDown(with e: NSEvent) { said("right \(at(e))") }
  override func scrollWheel(with e: NSEvent) { if e.scrollingDeltaY != 0 { said(e.scrollingDeltaY < 0 ? "scrolled down" : "scrolled up") } }
  override func keyDown(with e: NSEvent) { said("key \(e.charactersIgnoringModifiers ?? "")") }
}

final class Delegate: NSObject, NSApplicationDelegate, NSTableViewDataSource, NSTableViewDelegate {
  let window = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 620, height: 560), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
  let name = NSTextField(), notes = NSTextView(), status = NSTextField(labelWithString: "Ready"), color = NSPopUpButton(), gift = NSButton(checkboxWithTitle: "Gift wrap", target: nil, action: nil)
  let board = Board(), table = NSTableView()
  var commands = 0

  func say(_ s: String) { status.stringValue = s }
  @objc func save() { say("Saving"); DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in say("Saved \(name.stringValue) / \(notes.string) / \(color.titleOfSelectedItem ?? "") / \(gift.state == .on ? "gift" : "plain")") } }
  @objc func command() { commands += 1; say("Command \(commands)") }
  @objc func front() { NSApp.activate(ignoringOtherApps: true); say("Came forward") }
  func numberOfRows(in t: NSTableView) -> Int { 500 }
  func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row: Int) -> NSView? { NSTextField(labelWithString: "Entry \(row + 1)") }
  func tableViewSelectionDidChange(_ n: Notification) { if table.selectedRow >= 0 { say("Chose \(table.selectedRow + 1)") } }

  func applicationDidFinishLaunching(_ n: Notification) {
    let bar = NSMenu()
    for (title, entries) in [("Fixture", [("Quit", "terminate:", "q")]), ("Edit", [("Cut", "cut:", "x"), ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")]), ("Do", [("Command", "command", "k")])] {
      let item = NSMenuItem(), menu = NSMenu(title: title)
      for (t, action, key) in entries { let m = menu.addItem(withTitle: t, action: Selector(action), keyEquivalent: key); if action == "command" { m.target = self } }
      item.submenu = menu; bar.addItem(item)
    }
    NSApp.mainMenu = bar
    color.addItems(withTitles: ["Red", "Green", "Blue"]); color.setAccessibilityLabel("Color")
    name.setAccessibilityLabel("Name"); notes.setAccessibilityLabel("Notes"); status.setAccessibilityIdentifier("status")
    let saveButton = NSButton(title: "Save", target: self, action: #selector(save)), off = NSButton(title: "Closed", target: nil, action: nil), forward = NSButton(title: "Come forward", target: self, action: #selector(front))
    off.isEnabled = false
    let column = NSTableColumn(identifier: .init("a")); column.title = "Entries"; column.width = 200
    table.addTableColumn(column); table.dataSource = self; table.delegate = self; table.setAccessibilityLabel("Entries")
    let list = NSScrollView(), text = NSScrollView(); list.documentView = table; list.hasVerticalScroller = true; text.documentView = notes
    board.said = { [self] in say($0) }
    let v = window.contentView!
    for (view, x, y, w, h) in [(name, 20, 520, 200, 24), (text, 20, 430, 200, 80), (color, 20, 395, 120, 26), (gift, 20, 365, 120, 20), (saveButton, 20, 325, 80, 30), (off, 110, 325, 80, 30), (forward, 20, 290, 130, 30), (status, 20, 255, 580, 20), (list, 240, 290, 340, 250), (board, 20, 20, 560, 220)] as [(NSView, Int, Int, Int, Int)] {
      view.frame = NSRect(x: x, y: y, width: w, height: h); v.addSubview(view)
    }
    notes.frame = NSRect(x: 0, y: 0, width: 200, height: 80); notes.isEditable = true; notes.isRichText = false
    window.title = "Fixture"; window.isReleasedWhenClosed = false
    window.orderBack(nil)
    print("ready"); fflush(stdout)
  }
}

let app = NSApplication.shared, delegate = Delegate()
app.setActivationPolicy(CommandLine.arguments.contains("--regular") ? .regular : .accessory)
app.delegate = delegate
Thread.detachNewThread { while readLine() != nil {}; exit(0) }  // goes when the tests go
app.run()
