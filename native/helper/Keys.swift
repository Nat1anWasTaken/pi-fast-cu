// Keys by name, for the US layout. Letters are sent with their text, so the layout in use does not matter.
import CoreGraphics

let keyCodes: [String: CGKeyCode] = [
  "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
  "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33,
  "i": 34, "p": 35, "return": 36, "enter": 36, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47,
  "tab": 48, "space": 49, "`": 50, "backspace": 51, "delete": 51, "escape": 53, "esc": 53, "forwarddelete": 117, "home": 115, "end": 119,
  "pageup": 116, "pagedown": 121, "left": 123, "right": 124, "down": 125, "up": 126, "arrowleft": 123, "arrowright": 124, "arrowdown": 125, "arrowup": 126,
  "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111,
]
let shifted: [Character: Character] = [
  "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9", ")": "0", "_": "-", "+": "=",
  "{": "[", "}": "]", "|": "\\", ":": ";", "\"": "'", "<": ",", ">": ".", "?": "/", "~": "`",
]

struct Chord: Equatable { var key: String; var code: CGKeyCode; var flags: CGEventFlags }

func chord(_ text: String) -> Chord? {
  var parts = text.lowercased().split(separator: "+", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
  if text.hasSuffix("+") { parts = parts.filter { !$0.isEmpty } + ["="] }  // "cmd++"
  guard var last = parts.popLast() else { return nil }
  var flags: CGEventFlags = []
  if last.count == 1, let base = shifted[Character(last)] { last = String(base); flags.insert(.maskShift) }
  guard let code = keyCodes[last] else { return nil }
  for p in parts {
    switch p {
    case "cmd", "command", "super", "meta", "⌘": flags.insert(.maskCommand)
    case "shift", "⇧": flags.insert(.maskShift)
    case "alt", "opt", "option", "⌥": flags.insert(.maskAlternate)
    case "ctrl", "control", "⌃": flags.insert(.maskControl)
    default: return nil
    }
  }
  return Chord(key: last, code: code, flags: flags)
}
