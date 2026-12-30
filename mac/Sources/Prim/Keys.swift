/// キーの書き方（Ghostty と同じ `super+alt+l`）を、型にする所。

/// 一緒に押すキー。
struct Mods: OptionSet, Hashable, Sendable {
  let rawValue: Int

  static let control = Mods(rawValue: 1)
  static let option = Mods(rawValue: 2)
  static let shift = Mods(rawValue: 4)
  static let command = Mods(rawValue: 8)

  init(rawValue: Int) { self.rawValue = rawValue }

  private static let names: [String: Mods] = [
    "ctrl": .control, "control": .control, "alt": .option, "opt": .option, "option": .option,
    "shift": .shift, "super": .command, "cmd": .command, "command": .command,
  ]

  init?(name: String) {
    guard let found = Self.names[name] else { return nil }
    self = found
  }
}

/// キーの名前。1 字のキーは小文字。ほかは `enter`・`tab`・`left`・`page_up` など。
struct KeyName: Hashable, Sendable {
  let text: String

  /// Ghostty と同じ別名（`arrow_left`・`return`・`bracket_left`）。`_` と `-` は、あってもなくても同じ。
  private static let names: [String: String] = [
    "enter": "enter", "return": "enter", "tab": "tab", "escape": "escape", "esc": "escape",
    "space": "space", "backspace": "backspace", "bs": "backspace", "delete": "delete",
    "del": "delete", "left": "left", "arrowleft": "left", "right": "right", "arrowright": "right",
    "up": "up", "arrowup": "up", "down": "down", "arrowdown": "down", "home": "home", "end": "end",
    "pageup": "page_up", "pagedown": "page_down", "minus": "-", "equal": "=", "plus": "+",
    "comma": ",", "period": ".", "slash": "/", "backslash": "\\", "quote": "'", "semicolon": ";",
    "backtick": "`", "backquote": "`", "bracketleft": "[", "bracketright": "]",
  ]

  init?(text: String) {
    if text.count == 1 {
      self.text = text.lowercased()
      return
    }
    let plain = text.lowercased().filter { $0 != "_" && $0 != "-" }
    guard let found = Self.names[plain] else { return nil }
    self.text = found
  }
}

struct KeyStroke: Hashable, Sendable {
  let mods: Mods
  let key: KeyName

  init(mods: Mods, key: KeyName) {
    self.mods = mods
    self.key = key
  }

  /// `super+shift+d` を読む。`+` そのもののキーは、最後に `+` を重ねて書く（`super++`）。
  init?(text: String) {
    let trimmed = text.filter { !$0.isWhitespace }
    let isPlus = trimmed == "+" || trimmed.hasSuffix("++")
    let body = trimmed == "+" ? "" : isPlus ? String(trimmed.dropLast(2)) : trimmed
    let words =
      body.isEmpty
      ? [] : body.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
    let mods = words.compactMap(Mods.init(name:))
    let rest = words.filter { Mods(name: $0) == nil }
    let keys = isPlus ? ["+"] + rest : rest
    guard keys.count == 1, let key = keys.first.flatMap(KeyName.init(text:)) else { return nil }
    self.init(mods: mods.reduce(Mods()) { $0.union($1) }, key: key)
  }
}

/// 押す順。`ctrl+b>v` は、先に Ctrl+B、次に v。
struct Trigger: Hashable, Sendable {
  let lead: KeyStroke?
  let key: KeyStroke

  init(lead: KeyStroke?, key: KeyStroke) {
    self.lead = lead
    self.key = key
  }

  init?(text: String) {
    // `>` そのもののキーは、先頭か `+` の後ろにある（`>`、`super+>`、`ctrl+b>>`）
    let marks = text.indices.filter { at in
      text[at] == ">" && at != text.startIndex && text[text.index(before: at)] != "+"
    }
    if let mark = marks.first {
      guard let lead = KeyStroke(text: String(text[..<mark])),
        let key = KeyStroke(text: String(text[text.index(after: mark)...]))
      else { return nil }
      self.init(lead: lead, key: key)
    } else {
      guard let key = KeyStroke(text: text) else { return nil }
      self.init(lead: nil, key: key)
    }
  }
}

/// 1 から数える番号（タブ・Space）。
struct Ordinal: Hashable, Sendable {
  let number: Int

  init?(number: Int) {
    guard (1...99).contains(number) else { return nil }
    self.number = number
  }

  init?(text: String) {
    guard let number = Int(text) else { return nil }
    self.init(number: number)
  }
}
