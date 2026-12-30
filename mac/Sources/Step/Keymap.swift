/// キーと操作の割り当て。設定の書き方は、今の DivTerm（Ghostty 風）と同じ。

enum Action: Hashable, Sendable {
  case splitRight, splitDown
  case nextPane, previousPane, closePane
  case focusPane(Toward)
  case resizePane(Toward)
  case newTab, nextTab, previousTab
  case tabAt(Ordinal)
  case newSpace, nextSpace, previousSpace
  case spaceAt(Ordinal)
  case toggleSidebar, reloadConfig
  case copy, paste, selectAll
  case closeTab, toggleZoom
  case increaseFontSize, decreaseFontSize, resetFontSize
  case newWorktree
  /// 画面と、さかのぼれる分を消す。
  case clearPane
  case renameSpace
  /// 決まった文字を、中のプログラムに送る。
  case sendText(Label)
  /// プラグインの操作（`plugin:hd.github.toggle`）。
  case plugin(Label)
}

struct Binding: Hashable, Sendable {
  let trigger: Trigger
  let action: Action
}

enum Resolution: Hashable, Sendable {
  case action(Action)
  /// 中のプログラムに渡す。
  case pass
  /// どこにも渡さない。
  case ignore
  /// 1 つ目のキーを受けた。次のキーを待つ。
  case lead(KeyStroke)
}

/// 設定の 1 行を読んだ結果。
enum Reading: Hashable, Sendable {
  case bound(Binding)
  case unbound(Trigger)
  /// このアプリには、まだない操作。前の設定を、誤りにしない。
  case unknown(Label)
}

/// `vn` のペインで、アプリが受けずに nvim へ渡すキー。設定の `vsmode-keys-file` のキー表 `vnvim`。
struct VsmodeKeys: Hashable, Sendable {
  /// いつも渡すキー。
  let keys: Set<KeyStroke>
  /// 文字を選んでいない時だけ渡すキー（選んでいれば、アプリがコピーする）。
  let unlessSelected: Set<KeyStroke>

  static let none = VsmodeKeys(keys: [], unlessSelected: [])

  var all: Set<KeyStroke> { keys.union(unlessSelected) }

  /// Ghostty の書き方のファイルから読む。キー表 `vnvim` のほかの行は使わない。
  static func reading(_ values: [Label]) -> VsmodeKeys {
    let table = "vnvim/"
    let flags = ["unconsumed:", "performable:", "global:", "all:"]
    let performable = "performable:"
    let keys = values.reduce([Label: KeyStroke]()) { found, value in
      guard value.text.hasPrefix(table) else { return found }
      let binding = value.text.dropFirst(table.count)
      // `vnvim/` だけの行は、キー表を空にして始める印
      guard !binding.isEmpty else { return [:] }
      let bare = flags.reduce(Label(text: "\(binding)")) { name, flag in
        name.text.hasPrefix(flag) ? Label(text: "\(name.text.dropFirst(flag.count))") : name
      }
      guard let cut = bare.text.firstIndex(of: "="),
        let stroke = KeyStroke(text: "\(bare.text[..<cut])")
      else { return found }
      return found.merging([Label(text: "\(binding)"): stroke]) { $1 }
    }
    let held = keys.filter { $0.key.text.contains(performable) }
    let plain = keys.filter { !$0.key.text.contains(performable) }
    return VsmodeKeys(keys: Set(plain.values), unlessSelected: Set(held.values))
  }
}

/// 打つ先のペインで、何が動いているか。
enum Mode: Hashable, Sendable {
  case plain
  /// `vn`（印 `vsmode=on`）。
  case vsmode
  /// `vn` で、端末の側で文字を選んでいる。
  case vsmodeSelecting
}

struct Keymap: Hashable, Sendable {
  /// 先にあるものが勝つ。
  let bindings: [Binding]
  let vsmode: VsmodeKeys

  init(bindings: [Binding], vsmode: VsmodeKeys = .none) {
    self.bindings = bindings
    self.vsmode = vsmode
  }

  func with(vsmode: VsmodeKeys) -> Keymap { Keymap(bindings: bindings, vsmode: vsmode) }
}

/// Cmd のキーを、nvim が `<D-…>` と読める形（CSI u）にする。端末は、Cmd のキーを送る形を持たない。
func encoded(_ stroke: KeyStroke) -> Label? {
  let weights: [(Mods, Ordinal?)] = [
    (.shift, Ordinal(number: 1)), (.option, Ordinal(number: 2)), (.control, Ordinal(number: 4)),
    (.command, Ordinal(number: 8)),
  ]
  let held = weights.filter { stroke.mods.contains($0.0) }.compactMap(\.1?.number)
  let mods = held.reduce(1, +)
  let letters: [Label: Label] = [
    Label(text: "left"): Label(text: "D"), Label(text: "right"): Label(text: "C"),
    Label(text: "up"): Label(text: "A"), Label(text: "down"): Label(text: "B"),
    Label(text: "home"): Label(text: "H"), Label(text: "end"): Label(text: "F"),
  ]
  let tildes: [Label: Label] = [
    Label(text: "delete"): Label(text: "3"), Label(text: "page_up"): Label(text: "5"),
    Label(text: "page_down"): Label(text: "6"),
  ]
  let codes: [Label: Label] = [
    Label(text: "enter"): Label(text: "13"), Label(text: "tab"): Label(text: "9"),
    Label(text: "escape"): Label(text: "27"), Label(text: "space"): Label(text: "32"),
    Label(text: "backspace"): Label(text: "127"),
  ]
  let name = Label(text: stroke.key.text)
  if let letter = letters[name] { return Label(text: "\u{1b}[1;\(mods)\(letter.text)") }
  if let number = tildes[name] { return Label(text: "\u{1b}[\(number.text);\(mods)~") }
  if let code = codes[name] { return Label(text: "\u{1b}[\(code.text);\(mods)u") }
  guard name.text.unicodeScalars.count == 1, let scalar = name.text.unicodeScalars.first else {
    return nil
  }
  return Label(text: "\u{1b}[\(scalar.value);\(mods)u")
}

private func named(_ name: Label) -> Action? {
  let plain: [(Label, Action)] = [
    (Label(text: "split_right"), .splitRight), (Label(text: "split_down"), .splitDown),
    (Label(text: "next_pane"), .nextPane), (Label(text: "previous_pane"), .previousPane),
    (Label(text: "close_pane"), .closePane), (Label(text: "new_tab"), .newTab),
    (Label(text: "next_tab"), .nextTab), (Label(text: "previous_tab"), .previousTab),
    (Label(text: "new_space"), .newSpace), (Label(text: "next_space"), .nextSpace),
    (Label(text: "previous_space"), .previousSpace),
    (Label(text: "toggle_sidebar"), .toggleSidebar),
    (Label(text: "reload_config"), .reloadConfig), (Label(text: "copy"), .copy),
    (Label(text: "copy_to_clipboard"), .copy), (Label(text: "paste"), .paste),
    (Label(text: "paste_from_clipboard"), .paste), (Label(text: "select_all"), .selectAll),
    (Label(text: "close_tab"), .closeTab), (Label(text: "toggle_zoom"), .toggleZoom),
    (Label(text: "toggle_split_zoom"), .toggleZoom),
    (Label(text: "increase_font_size"), .increaseFontSize),
    (Label(text: "decrease_font_size"), .decreaseFontSize),
    (Label(text: "reset_font_size"), .resetFontSize), (Label(text: "new_worktree"), .newWorktree),
    (Label(text: "clear_pane"), .clearPane), (Label(text: "clear_screen"), .clearPane),
    (Label(text: "rename_space"), .renameSpace),
    (Label(text: "rename_workspace"), .renameSpace),
  ]
  if let found = plain.first(where: { $0.0 == name }) { return found.1 }
  let parts = name.text.split(separator: ":", maxSplits: 1).map { Label(text: "\($0)") }
  guard parts.count == 2, let head = parts.first, let value = parts.last else { return nil }
  if head.text == "goto_tab" { return Ordinal(text: value.text).map(Action.tabAt) }
  if head.text == "goto_space" { return Ordinal(text: value.text).map(Action.spaceAt) }
  if head.text == "text" { return .sendText(value) }
  if head.text == "plugin" { return .plugin(value) }
  if head.text == "focus_pane" { return Toward(name: value.text).map(Action.focusPane) }
  if head.text == "resize_pane" { return Toward(name: value.text).map(Action.resizePane) }
  return nil
}

/// `keybind` の値（`super+d=split_right`）を読む。
func reading(_ value: Label) -> Reading {
  // `=` そのもののキーは、先頭か `+` の後ろにある（`super+==increase_font_size`）
  let text = value.text
  let marks = text.indices.filter { at in
    text[at] == "=" && at != text.startIndex && text[text.index(before: at)] != "+"
  }
  guard let mark = marks.first, let trigger = Trigger(text: "\(text[..<mark])") else {
    return .unknown(value)
  }
  let name = Label(text: "\(text[text.index(after: mark)...])".filter { !$0.isWhitespace })
  if name.text == "unbind" { return .unbound(trigger) }
  return named(name).map { .bound(Binding(trigger: trigger, action: $0)) } ?? .unknown(value)
}

extension Keymap {
  /// 今の DivTerm の既定のうち、このアプリにある操作。
  static let standard: Keymap = {
    let table: [(Label, Action)] =
      [
        (Label(text: "ctrl+b>v"), .splitRight), (Label(text: "super+shift+enter"), .splitRight),
        (Label(text: "super+d"), .splitRight), (Label(text: "ctrl+b>-"), .splitDown),
        (Label(text: "super+enter"), .splitDown), (Label(text: "super+shift+d"), .splitDown),
        (Label(text: "ctrl+b>h"), .focusPane(.left)),
        (Label(text: "super+alt+left"), .focusPane(.left)),
        (Label(text: "super+left"), .focusPane(.left)), (Label(text: "ctrl+b>k"), .focusPane(.up)),
        (Label(text: "super+up"), .focusPane(.up)), (Label(text: "super+alt+up"), .focusPane(.up)),
        (Label(text: "ctrl+b>j"), .focusPane(.down)),
        (Label(text: "super+down"), .focusPane(.down)),
        (Label(text: "super+alt+down"), .focusPane(.down)),
        (Label(text: "ctrl+b>l"), .focusPane(.right)),
        (Label(text: "super+alt+right"), .focusPane(.right)),
        (Label(text: "super+right"), .focusPane(.right)),
        (Label(text: "ctrl+b><"), .resizePane(.left)),
        (Label(text: "super+ctrl+left"), .resizePane(.left)),
        (Label(text: "super+shift+left"), .resizePane(.left)),
        (Label(text: "super+shift+down"), .resizePane(.down)),
        (Label(text: "super+ctrl+down"), .resizePane(.down)),
        (Label(text: "super+shift+up"), .resizePane(.up)),
        (Label(text: "super+ctrl+up"), .resizePane(.up)),
        (Label(text: "ctrl+b>>"), .resizePane(.right)),
        (Label(text: "super+ctrl+right"), .resizePane(.right)),
        (Label(text: "super+shift+right"), .resizePane(.right)),
        (Label(text: "ctrl+b>tab"), .nextPane), (Label(text: "super+]"), .nextPane),
        (Label(text: "ctrl+b>shift+tab"), .previousPane), (Label(text: "super+["), .previousPane),
        (Label(text: "ctrl+b>x"), .closePane), (Label(text: "super+w"), .closePane),
        (Label(text: "ctrl+b>c"), .newTab), (Label(text: "super+t"), .newTab),
        (Label(text: "ctrl+b>n"), .nextTab), (Label(text: "super+shift+]"), .nextTab),
        (Label(text: "ctrl+tab"), .nextTab), (Label(text: "ctrl+b>p"), .previousTab),
        (Label(text: "super+shift+["), .previousTab), (Label(text: "ctrl+shift+tab"), .previousTab),
        (Label(text: "ctrl+b>shift+n"), .newSpace), (Label(text: "super+alt+o"), .newSpace),
        (Label(text: "super+alt+["), .previousSpace), (Label(text: "super+alt+]"), .nextSpace),
        (Label(text: "super+c"), .copy), (Label(text: "super+v"), .paste),
        (Label(text: "super+a"), .selectAll), (Label(text: "ctrl+b>shift+x"), .closeTab),
        (Label(text: "super+alt+w"), .closeTab), (Label(text: "ctrl+b>z"), .toggleZoom),
        (Label(text: "super+shift+z"), .toggleZoom), (Label(text: "super+="), .increaseFontSize),
        (Label(text: "super++"), .increaseFontSize), (Label(text: "super+-"), .decreaseFontSize),
        (Label(text: "super+0"), .resetFontSize),
        (Label(text: "ctrl+b>shift+g"), .newWorktree), (Label(text: "ctrl+b>b"), .toggleSidebar),
        (Label(text: "super+alt+b"), .toggleSidebar),
        (Label(text: "super+shift+,"), .reloadConfig),
        (Label(text: "super+k"), .clearPane), (Label(text: "super+alt+r"), .renameSpace),
        (Label(text: "ctrl+b>shift+w"), .renameSpace),
        (Label(text: "ctrl+b>shift+r"), .reloadConfig),
        // 行頭まで消す（Ctrl+U）、単語単位の移動（Esc b・Esc f）
        (Label(text: "super+backspace"), .sendText(Label(text: "\u{15}"))),
        (Label(text: "alt+left"), .sendText(Label(text: "\u{1b}b"))),
        (Label(text: "alt+right"), .sendText(Label(text: "\u{1b}f"))),
      ]
      + (1...9).compactMap(Ordinal.init(number:)).flatMap { number -> [(Label, Action)] in
        [
          (Label(text: "super+\(number.number)"), .tabAt(number)),
          (Label(text: "ctrl+b>\(number.number)"), .tabAt(number)),
          (Label(text: "super+alt+\(number.number)"), .spaceAt(number)),
        ]
      }
    let bindings = table.compactMap { text, action in
      Trigger(text: text.text).map { Binding(trigger: $0, action: action) }
    }
    return Keymap(bindings: bindings)
  }()

  /// 設定の 1 行を足す。同じキーの前の割り当ては消える。
  func applying(_ reading: Reading) -> Keymap {
    switch reading {
    case .bound(let binding):
      Keymap(
        bindings: [binding] + bindings.filter { $0.trigger != binding.trigger }, vsmode: vsmode)
    case .unbound(let trigger):
      Keymap(bindings: bindings.filter { $0.trigger != trigger }, vsmode: vsmode)
    case .unknown:
      self
    }
  }

  private func action(_ strokes: [KeyStroke], after lead: KeyStroke?) -> Action? {
    let found = strokes.compactMap { stroke in
      bindings.first { $0.trigger.lead == lead && $0.trigger.key == stroke }
    }
    return found.first?.action
  }

  /// 押したキーの行き先を決める。`strokes` は、同じ 1 回の押し方の、読み方の候補。
  /// 証明：Keymap.vim_keys_pass、Keymap.lead_never_leaks、Keymap.lead_ends
  func resolve(_ strokes: [KeyStroke], in mode: Mode, after lead: KeyStroke?) -> Resolution {
    let passed: Set<KeyStroke> =
      switch mode {
      case .plain: []
      case .vsmode: vsmode.all
      case .vsmodeSelecting: vsmode.keys
      }
    let isForVim = strokes.contains(where: passed.contains)
    guard let lead else {
      // 優先の順は、vnvim、アプリの割り当て、プログラム
      if isForVim { return .pass }
      if let action = action(strokes, after: nil) { return .action(action) }
      let leads = strokes.filter { stroke in bindings.contains { $0.trigger.lead == stroke } }
      return leads.first.map(Resolution.lead) ?? .pass
    }
    // 1 つ目のキーを 2 回押すと、そのキーそのものが中のプログラムに届く
    if strokes.contains(lead) { return .pass }
    if let action = action(strokes, after: lead) { return .action(action) }
    // vnvim のキーは、`vn` のペインではアプリの操作ではない。1 つ目のキーを取り消すだけにする
    if isForVim { return .ignore }
    // Cmd のキーは 1 つで完結する操作なので、そちらを行う
    let withCommand = strokes.filter { $0.mods.contains(.command) }
    if let action = action(withCommand, after: nil) { return .action(action) }
    // 割り当てのないキーは、取り消すだけ。文字が中に入ると、打ち間違いが実行される
    return .ignore
  }
}
