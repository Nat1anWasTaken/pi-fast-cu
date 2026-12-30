// A launcher's bar: it takes the keyboard and leaves the app in front where it is. That app's pages then have no focus.
// Says "keys" once it has them and "lost" if something takes them away. Goes when its stdin ends.
import AppKit

final class Bar: NSPanel {
  override var canBecomeKey: Bool { true }
  override func resignKey() { super.resignKey(); print("lost") }
}
setbuf(stdout, nil)
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let area = NSScreen.main!.visibleFrame
let bar = Bar(contentRect: NSRect(x: area.midX - 160, y: area.minY + 40, width: 320, height: 36), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
bar.level = .modalPanel; bar.hidesOnDeactivate = false
let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 36))
field.placeholderString = "pi-fast-cu test: has the keyboard"
bar.contentView!.addSubview(field)
Thread.detachNewThread { while readLine() != nil {}; exit(0) }
DispatchQueue.main.async { bar.makeKeyAndOrderFront(nil); bar.makeFirstResponder(field); print(bar.isKeyWindow ? "keys" : "none") }
app.run()
