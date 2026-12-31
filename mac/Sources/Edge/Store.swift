import AppKit
import Foundation
import Observation

/// 終わりの知らせが、どのつながりのものかを見分けるための入れ物。
@MainActor private final class LinkBox {
  weak var link: KeeperLink?
}

/// 状態を持つ、ただ 1 つの所。出来事を `reduce` に渡し、頼まれたことをする。
@MainActor @Observable final class Store {
  private(set) var desk = Desk.start
  private(set) var sessions: [PaneName: Session] = [:]
  private(set) var trouble = ""
  private(set) var board = Board.empty
  private(set) var showsSidebar = true
  /// 窓の背景の濃さ。設定の `background-opacity`。なければ、Ghostty の設定と同じ 0.95。
  private(set) var opacity = 0.95
  /// 背景の向こうを、ぼかすか。設定の `background-blur = false` で切る。
  private(set) var blurs = true
  /// 横の一覧の幅。境目を引いて変える。アプリが覚える。
  private(set) var sidebarWidth = Store.keptWidth()

  private static let widthKey = "sidebarWidth"
  private static func keptWidth() -> Double {
    let kept = UserDefaults.standard.double(forKey: widthKey)
    return kept == 0 ? 190 : min(max(kept, 90), 580)
  }

  func resizeSidebar(to width: Double) {
    sidebarWidth = min(max(width, 90), 580)
    UserDefaults.standard.set(sidebarWidth, forKey: Self.widthKey)
  }
  private(set) var marks = Marks.empty
  private(set) var manners = Manners.usual
  private(set) var notice = Label(text: "")
  /// 動いているサーバーが、古い版の時の知らせ。
  private(set) var stale = Label(text: "")
  /// タブの行の右端に出す文。
  var status = Label(text: "")
  /// プラグインのペインで動かすもの。開く時に、1 度だけ使う。
  var launches: [PaneName: Launch] = [:]
  var openings: [PaneName: Opening] = [:]
  /// 動いている、プラグインの操作の数。
  var running = 0
  /// 道具が出した知らせの数。
  private(set) var notices = 0
  /// ログインシェルの PATH。Finder から開いたアプリの PATH には、`gh` や `jq` の置き場がない。
  private(set) var loginPath: String?
  /// 打つ先のペインだけを、タブいっぱいに見せる。
  private(set) var isZoomed = false
  /// 名前を替えている Space。替えていなければ nil。
  var renaming: SpaceID?
  /// Space ごとの、ブランチと変更の数（`main ±3`）。横の一覧に出す。
  private(set) var gits: [SpaceID: Label] = [:]

  /// 横の一覧の幅を、始めの値に戻す。
  func resetSidebar() { resizeSidebar(to: 190) }

  /// Space ごとに、前のペインのフォルダのブランチと、変更の数を調べる。
  func watchGit() {
    Task { @MainActor in
      while true {
        let folders = desk.spaces.compactMap { space -> (SpaceID, String)? in
          let pane = space.tab?.focus ?? space.panes.first
          return pane.flatMap(Self.folder(of:)).map { (space.id, $0) }
        }
        let found = await Task.detached { folders.map { ($0.0, Self.git(in: $0.1)) } }.value
        gits = Dictionary(found.compactMap { id, text in text.map { (id, Label(text: $0)) } }) {
          first, _ in first
        }
        try? await Task.sleep(for: .seconds(5))
      }
    }
  }

  private nonisolated static func git(in folder: String) -> String? {
    let git = URL(fileURLWithPath: "/usr/bin/git")
    let branch = run(git, ["-C", folder, "rev-parse", "--abbrev-ref", "HEAD"])
    guard branch.status == 0 else { return nil }
    let changed = run(git, ["-C", folder, "status", "--porcelain"]).out
      .split(whereSeparator: \.isNewline).count
    let name = branch.out.trimmingCharacters(in: .whitespacesAndNewlines)
    return changed == 0 ? name : "\(name) ±\(changed)"
  }
  private var fontSize: CGFloat = 13
  /// 設定の `font-family` と `font-size`。なければ、Ghostty の既定（JetBrains Mono の 13）。
  private var fontFamily = Face.family
  private var baseSize: CGFloat = 13
  /// 作業ツリーを置く所（設定の `worktree-directory`）。
  private(set) var worktrees: Label?
  private var keymap = Keymap.standard
  private var lead: KeyStroke?
  private var host: KeeperLink?
  /// サーバーに、最後に言った並び。
  private var told = ""
  private var count = 0

  /// 試す時は、別の置き場にできる。
  static let home =
    ProcessInfo.processInfo.environment["DIVTERM_NEXT_HOME"].map { URL(fileURLWithPath: $0) }
    ?? FileManager.default.homeDirectoryForCurrentUser
  static let state = home.appendingPathComponent(".local/state/divterm-next")
  private static let saved = state.appendingPathComponent("desk.json")
  /// 版の名前のない道。`mac/install` が置く。
  static let cli = home.appendingPathComponent(".local/share/divterm-next/bin/divterm-next")

  private static func socket(_ name: PaneName) -> URL {
    state.appendingPathComponent("panes/\(name.text).sock")
  }

  /// 今、中のプログラムが動いている端末の名前。
  private static func alive() -> Set<String> {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = cli
    process.arguments = ["list"]
    process.environment = ProcessInfo.processInfo.environment.merging(["HOME": home.path]) { $1 }
    process.standardOutput = pipe
    guard (try? process.run()) != nil else { return [] }
    let said = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return Set(String(decoding: said, as: UTF8.self).split(separator: "\n").map(String.init))
  }

  /// 前の並びを読み、まだ動いているペインにつなぎ直す。
  func start() {
    readConfig()
    let read = try? JSONDecoder().decode(Desk.self, from: Data(contentsOf: Self.saved))
    desk = read ?? Desk.start
    let alive = Self.alive()
    for name in desk.panes {
      let record = Self.state.appendingPathComponent("panes/\(name.text).json")
      if alive.contains(name.text) {
        attach(name)
      } else if FileManager.default.fileExists(atPath: record.path) {
        // Mac を再起動した後。控えから、同じフォルダ・同じ会話で起こし直す
        spawn(name, near: nil)
      } else {
        handle(.ended(name))
      }
    }
    adopt(Array(alive))
    // 何もなければ、1 枚開いて始める
    if desk.panes.isEmpty, let name = fresh() { handle(.newTab(name)) }
    if let focus = desk.tab?.focus { focusSoon(focus) }
    watchStatus()
    watchLayout()
    watchGit()
    let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
    Task.detached {
      let said = Self.run(URL(fileURLWithPath: shell), ["-l", "-c", "printf %s \"$PATH\""])
      await MainActor.run {
        self.loginPath = said.status == 0 && !said.out.isEmpty ? said.out : nil
      }
    }
    listen()
    NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      self?.pressed(event) == .some(true) ? nil : event
    }
    // 押したペインを、打つ先にする
    NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
      let hit = event.window?.contentView?.hitTest(event.locationInWindow)
      let found = self?.sessions.first { _, session in hit?.isDescendant(of: session.view) == true }
      if let found { self?.handle(.focused(found.key)) }
      return event
    }
  }

  #if DEBUG
    /// 画面を触らずに確かめる口。`DIVTERM_NEXT_SHOT` に、絵を置く道を渡す。
    func rehearse() async {
      guard let shot = ProcessInfo.processInfo.environment["DIVTERM_NEXT_SHOT"] else { return }
      let steps: [(PaneName) -> DeskEvent] = [
        { .newTab($0) }, { .split(.side, $0) }, { .split(.stack, $0) }, { .newTab($0) },
      ]
      // 前の並びが戻っていれば、足さない
      for step in desk.panes.isEmpty ? steps : [] {
        if let name = fresh() { handle(step(name)) }
        try? await Task.sleep(for: .seconds(1.5))
      }
      if desk.panes.count == 4, desk.tab?.tree.leaves.count == 1 { handle(.stepTab(.previous)) }
      for (name, session) in sessions.sorted(by: { $0.key.text < $1.key.text }) {
        session.type("echo \(name.text); ls -G /\n")
      }
      try? await Task.sleep(for: .seconds(4))
      await pressAll(ProcessInfo.processInfo.environment["DIVTERM_NEXT_KEYS"] ?? "")
      if let report = ProcessInfo.processInfo.environment["DIVTERM_NEXT_MEASURE"] {
        let said = await measure(shot: shot)
        try? said.write(toFile: report, atomically: true, encoding: .utf8)
      }
      snap(to: shot)
    }

    private func snap(to path: String) {
      guard let view = NSApp.windows.first?.contentView,
        let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)
      else { return }
      view.cacheDisplay(in: view.bounds, to: image)
      try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    private static func summary(_ name: String, _ times: [Double]) -> String {
      let sorted = times.sorted()
      guard let most = sorted.last else { return "\(name)：測れません\n" }
      let middle = sorted[sorted.count / 2]
      let high = sorted[min(sorted.count * 95 / 100, sorted.count - 1)]
      let text = { (value: Double) in String(format: "%.1f", value) }
      return
        "\(name)：真ん中 \(text(middle))　95% \(text(high))　最大 \(text(most))（ミリ秒、\(sorted.count) 回）\n"
    }

    /// 速さと、日本語の変換中の画面を確かめる。画面の更新（60〜120 Hz）を待つ時間は、入らない。
    private func measure(shot: String) async -> String {
      guard let session = focused else { return "打つ先がありません\n" }
      let clock = ContinuousClock()
      let since = { (start: ContinuousClock.Instant) in
        Double((clock.now - start).components.attoseconds) / 1e15
          + Double((clock.now - start).components.seconds) * 1000
      }
      // 打ってから、描き終えるまで：キーを送る → 預かり役 → シェルの返し → 端末の部品 → 描く
      var typing: [Double] = []
      for _ in 0..<60 {
        let before = session.outs
        let start = clock.now
        session.type("a")
        while session.outs == before, since(start) < 500 { await Task.yield() }
        session.view.displayIfNeeded()
        typing.append(since(start))
        try? await Task.sleep(for: .milliseconds(25))
      }
      session.type("\u{15}")
      // タブを替えてから、描き終えるまで
      var switching: [Double] = []
      let tabs = desk.space?.tabs ?? []
      for round in 0..<20 where tabs.count > 1 {
        let target = tabs[round % tabs.count]
        guard target.id != desk.tab?.id else { continue }
        let start = clock.now
        handle(.pickedTab(target.id))
        while sessions[target.focus]?.view.isHidden != false, since(start) < 1000 {
          try? await Task.sleep(for: .microseconds(200))
        }
        NSApp.windows.first?.contentView?.displayIfNeeded()
        switching.append(since(start))
        try? await Task.sleep(for: .milliseconds(120))
      }
      // 日本語の変換中：下線の付いた字が、その場に出る。確定すると、シェルに届く
      let none = NSRange(location: NSNotFound, length: 0)
      if let view = focused?.view {
        view.setMarkedText(
          "にほんご", selectedRange: NSRange(location: 4, length: 0), replacementRange: none)
        try? await Task.sleep(for: .milliseconds(400))
        snap(to: shot + ".ime1.png")
        view.setMarkedText(
          "日本語", selectedRange: NSRange(location: 3, length: 0), replacementRange: none)
        try? await Task.sleep(for: .milliseconds(400))
        snap(to: shot + ".ime2.png")
        // 変換中に Ctrl+H を押しても、中のプログラムには届かない
        await pressAll("ctrl+b")
        view.insertText("日本語", replacementRange: none)
        try? await Task.sleep(for: .milliseconds(600))
      }
      let sizes = sessions.sorted { $0.key.text < $1.key.text }.map { name, session in
        let terminal = session.view.getTerminal()
        return "\(name.text) 画面 \(terminal.cols)x\(terminal.rows)\n"
      }
      return Self.summary("打ってから描くまで", typing) + Self.summary("タブの切り替え", switching)
        + sizes.joined()
    }

    /// キーを押したことにして、本物と同じ道（`pressed`）に流す。`wait:3` は、3 秒待つ。
    private func pressAll(_ script: String) async {
      let codes: [String: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "b": 11, "v": 9, "c": 8, "t": 17, "w": 13, "l": 37, "x": 7,
        "i": 34,
        "g": 5, "z": 6, "=": 24, "-": 27, "0": 29,
      ]
      let flags: [(Mods, NSEvent.ModifierFlags)] = [
        (.control, .control), (.option, .option), (.shift, .shift), (.command, .command),
      ]
      for word in script.split(separator: " ").map(String.init) {
        if word.hasPrefix("wait:") {
          try? await Task.sleep(for: .seconds(Double(word.dropFirst(5)) ?? 1))
          continue
        }
        guard let stroke = KeyStroke(text: word) else { continue }
        let code = codes[stroke.key.text] ?? Self.special.first { $0.value == stroke.key.text }?.key
        let held = flags.filter { stroke.mods.contains($0.0) }.reduce(NSEvent.ModifierFlags()) {
          $0.union($1.1)
        }
        let event = NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: held, timestamp: 0,
          windowNumber: NSApp.windows.first?.windowNumber ?? 0, context: nil,
          characters: stroke.key.text, charactersIgnoringModifiers: stroke.key.text,
          isARepeat: false, keyCode: code ?? 0)
        if let event { NSApp.postEvent(event, atStart: false) }
        try? await Task.sleep(for: .seconds(1.2))
      }
    }
  #endif

  /// 端末の預かり役が控えた、今のフォルダ。
  static func folder(of name: PaneName) -> String? {
    let record = state.appendingPathComponent("panes/\(name.text).json")
    let read = (try? Data(contentsOf: record)).flatMap {
      try? JSONSerialization.jsonObject(with: $0)
    }
    return (read as? [String: Any])?["folder"] as? String
  }

  func reply(_ line: [String: Any]) { host?.send(line) }

  func mark(pane: PaneName, _ given: [Mark]) { marks = marks.marking(pane: pane, given) }

  func mark(space: SpaceID, _ given: [Mark]) { marks = marks.marking(space: space, given) }

  /// 道具の知らせを、窓の中に、しばらく出す。
  func notify(_ text: Label) {
    notice = text
    notices += 1
    Task { @MainActor in
      try? await Task.sleep(for: .seconds(6))
      if self.notice == text { self.notice = Label(text: "") }
    }
  }

  /// タブの名前。付けた名前がなければ、打つ先のフォルダ。
  func title(of tab: Tab) -> Label {
    tab.label ?? sessions[tab.focus]?.folder ?? Label(text: "…")
  }

  func handle(_ event: DeskEvent) {
    // 新しいペインは、今いるフォルダで始める
    let near = (desk.tab?.focus).flatMap(Self.folder(of:))
    let (next, effects) = reduce(desk, event)
    desk = next
    try? JSONEncoder().encode(next).write(to: Self.saved, options: .atomic)
    tellLayout()
    for effect in effects {
      switch effect {
      case .spawn(let name):
        // もう動いている端末なら、始めずに、つなぐだけ
        if adopting.remove(name) != nil { attach(name) } else { spawn(name, near: near) }
      case .close(let name): sessions[name]?.close()
      case .focus(let name): focusSoon(name)
      }
    }
  }

  /// 今の DivTerm の設定ファイルを、そのまま読む。書き換えない。知らない行は、飛ばす。
  private func readConfig() {
    let path = Self.home.appendingPathComponent(".config/divterm/config")
    let text = (try? String(contentsOf: path, encoding: .utf8)) ?? ""
    let pairs = text.split(whereSeparator: \.isNewline).compactMap { line -> (String, String)? in
      let parts = line.split(separator: "=", maxSplits: 1).map {
        $0.trimmingCharacters(in: .whitespaces)
      }
      return parts.count == 2 ? (parts[0], parts[1]) : nil
    }
    let all = { (key: String) in pairs.filter { $0.0 == key }.map { Label(text: $0.1) } }
    let values = all("keybind")
    opacity =
      all("background-opacity").last.flatMap { Double($0.text) }.map { min(max($0, 0.2), 1) }
      ?? 0.95
    fontFamily = all("font-family").last?.text ?? Face.family
    baseSize =
      all("font-size").last.flatMap { Double($0.text) }.map { CGFloat(min(max($0, 6), 40)) } ?? 13
    resize(font: baseSize)
    blurs = all("background-blur").last?.text != "false"
    let compat: Compat = all("herdr-compat").last == Label(text: "true") ? .on : .off
    // 切の間は、プラグインのフォルダも読まない
    let (plugins, unread) = compat == .on ? Self.plugins(all("herdr-plugin")) : ([], [])
    worktrees = all("worktree-directory").last.map {
      Label(text: $0.text.replacingOccurrences(of: "~", with: Self.home.path))
    }
    manners = Manners(
      compat: compat, ignored: Set(all("herdr-plugin-ignore")), plugins: plugins,
      skipped: all("tab-number-skip").last, status: all("tab-bar-status-command").last)
    let readings = values.map(reading)
    // `vn` のキー表。Ghostty の設定と同じファイルを、読むだけ
    let vsmodeFile = all("vsmode-keys-file").last.map {
      URL(fileURLWithPath: $0.text.replacingOccurrences(of: "~", with: Self.home.path))
    }
    let vsmodeText = vsmodeFile.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    let vsmodeValues = vsmodeText.split(whereSeparator: \.isNewline).compactMap { line -> Label? in
      let parts = line.split(separator: "=", maxSplits: 1).map {
        $0.trimmingCharacters(in: .whitespaces)
      }
      return parts.count == 2 && parts[0] == "keybind" ? Label(text: parts[1]) : nil
    }
    keymap = readings.reduce(Keymap.standard) { $0.applying($1) }
      .with(vsmode: VsmodeKeys.reading(vsmodeValues))
    let unknown = readings.filter { if case .unknown = $0 { true } else { false } }.count
    let skipped = unknown == 0 ? [] : ["設定：まだない操作 \(unknown) 行を飛ばしました"]
    trouble = (skipped + unread.map { "プラグイン：\($0)" }).joined(separator: "　")
  }

  private static let special: [UInt16: String] = [
    36: "enter", 76: "enter", 48: "tab", 53: "escape", 49: "space", 51: "backspace", 117: "delete",
    123: "left", 124: "right", 125: "down", 126: "up", 115: "home", 119: "end", 116: "page_up",
    121: "page_down",
  ]

  /// 押し方の、読み方の候補。記号は、配列によって Shift で出るキーが違うので、出た字でも照らす。
  private static func strokes(_ event: NSEvent) -> [KeyStroke] {
    let flags = event.modifierFlags
    let pairs: [(NSEvent.ModifierFlags, Mods)] = [
      (.control, .control), (.option, .option), (.shift, .shift), (.command, .command),
    ]
    let mods = pairs.filter { flags.contains($0.0) }.reduce(Mods()) { $0.union($1.1) }
    if let name = special[event.keyCode].flatMap(KeyName.init(text:)) {
      return [KeyStroke(mods: mods, key: name)]
    }
    let plain = event.charactersIgnoringModifiers.flatMap { KeyName(text: $0.lowercased()) }
    let base = event.characters(byApplyingModifiers: []).flatMap { KeyName(text: $0) }
    let based = base.map { KeyStroke(mods: mods, key: $0) }
    let shifted = plain.map { KeyStroke(mods: mods.subtracting(.shift), key: $0) }
    return [based, shifted].compactMap { $0 }
  }

  /// 押したキーを、アプリで受けたか。受けなければ、中のプログラムに渡る。
  private func pressed(_ event: NSEvent) -> Bool {
    // 変換中は、どのキーも入力の仕組みに渡す。アプリの操作も、中のプログラムへの直の送りも、止める
    if let view = focused?.view, view.isComposing {
      view.interpretKeyEvents([event])
      return true
    }
    let strokes = Self.strokes(event)
    let focus = desk.tab?.focus
    let isVim = focus.flatMap { marks.panes[$0]?[Label(text: "vsmode")] } == Label(text: "on")
    let isSelecting = focus.flatMap { sessions[$0]?.view.selectionActive } ?? false
    let mode: Mode = isVim ? (isSelecting ? .vsmodeSelecting : .vsmode) : .plain
    let resolution = keymap.resolve(strokes, in: mode, after: lead)
    lead = nil
    switch resolution {
    case .pass:
      // Cmd のキーは、端末がそのままでは送らない。`vn` には、読める形にして送る
      let isCommand = strokes.first?.mods.contains(.command) == true
      let isListed = strokes.contains(where: keymap.vsmode.all.contains)
      guard isVim, isCommand || isListed, let text = strokes.first.flatMap(encoded), let focus
      else {
        return false
      }
      sessions[focus]?.type(text.text)
      return true
    case .ignore: return true
    case .lead(let stroke):
      lead = stroke
      return true
    case .action(let action):
      perform(action)
      return true
    }
  }

  private var focused: Session? { (desk.tab?.focus).flatMap { sessions[$0] } }

  private func resize(font size: CGFloat) {
    fontSize = size
    for session in sessions.values {
      session.view.font = Face.terminal(family: fontFamily, size: size)
    }
  }

  /// iPhone が、新しい端末を頼んだ。見ていたペインの Space に、タブを足す。Space を頼まれたら、新しい Space に。
  /// アプリの外で始まって、もう動いている端末（`divterm-next shell`、iPhone から開いたもの）。
  private var adopting: Set<PaneName> = []

  /// 並びにない、動いている端末を、新しいタブとして並べる。iPhone と同じものが見える。
  func adopt(_ names: [String]) {
    for name in names.sorted().compactMap(PaneName.init(text:))
    where !desk.panes.contains(name) && sessions[name] == nil {
      adopting.insert(name)
      handle(.newTab(name))
    }
  }

  /// 新しい Space を作り、1 枚開く。空の Space は作らない。
  func openSpace() {
    handle(.newSpace)
    if let name = fresh() { handle(.newTab(name)) }
  }

  func openForPhone(isSpace: Bool, near: String?) {
    if let near = near.flatMap(PaneName.init(text:)), desk.panes.contains(near) {
      handle(.shownPane(near))
    }
    if isSpace { handle(.newSpace) }
    if let name = fresh() { handle(.newTab(name)) }
  }

  func perform(_ action: Action) {
    let opening = { (event: (PaneName) -> DeskEvent) in
      if let name = self.fresh() { self.handle(event(name)) }
    }
    switch action {
    case .splitRight: opening { .split(.side, $0) }
    case .splitDown: opening { .split(.stack, $0) }
    case .newTab: opening { .newTab($0) }
    case .focusPane(let toward):
      if let focus = desk.tab?.focus { handle(.focusToward(focus, toward)) }
    case .resizePane(let toward):
      if let focus = desk.tab?.focus { handle(.resized(focus, toward)) }
    case .nextPane: handle(.stepPane(.next))
    case .previousPane: handle(.stepPane(.previous))
    case .closePane: handle(.close)
    case .nextTab: handle(.stepTab(.next))
    case .previousTab: handle(.stepTab(.previous))
    case .tabAt(let at):
      // 番号を付けないタブ（`GitHub`）は、数えない
      let counted = manners.counted(desk.space?.tabs ?? [])
      if counted.indices.contains(at.number - 1) { handle(.pickedTab(counted[at.number - 1].id)) }
    case .plugin(let name):
      if case .failure(let refusal) = runDeed(name, url: nil, from: nil) {
        notify(Label(text: refusal.message))
      }
    case .newSpace: openSpace()
    case .nextSpace: handle(.stepSpace(.next))
    case .previousSpace: handle(.stepSpace(.previous))
    case .spaceAt(let at): handle(.spaceAt(at))
    case .toggleSidebar: showsSidebar.toggle()
    case .reloadConfig: readConfig()
    case .copy:
      if let view = focused?.view, view.selectionActive { view.copy(self) }
    case .paste: focused?.view.paste(self)
    case .selectAll: focused?.view.selectAll(self)
    case .closeTab: handle(.closeTab)
    case .toggleZoom: isZoomed.toggle()
    case .increaseFontSize: resize(font: min(fontSize + 1, 40))
    case .decreaseFontSize: resize(font: max(fontSize - 1, 6))
    case .resetFontSize: resize(font: baseSize)
    case .newWorktree: newWorktree()
    case .clearPane:
      // 手元の画面とさかのぼれる分を消し、中のプログラムに描き直させる（Ctrl+L）
      focused?.view.feed(text: "\u{1b}[3J\u{1b}[H\u{1b}[2J")
      focused?.type("\u{0c}")
    case .renameSpace: renaming = desk.space?.id
    case .sendText(let text):
      if let focus = desk.tab?.focus { sessions[focus]?.type(text.text) }
    }
  }

  /// サーバーから、`claude` の様子と使用量を聞く。切れたら、つなぎ直す。
  private func listen() {
    let socket = Self.state.appendingPathComponent("host.sock")
    let box = LinkBox()
    let made = KeeperLink(
      socket: socket,
      onLine: { [weak self] value in
        let heard = Self.heard(value)
        let isOld = (value["hello"] as? [String: Any]).map { $0["tools"] == nil }
        let open = (value["open"] as? [String: Any]).map {
          (isSpace: $0["reach"] as? String == "space", near: $0["near"] as? String)
        }
        let terms = (value["panes"] as? [[String: Any]])?.filter { $0["kind"] as? String == "term" }
          .compactMap { $0["name"] as? String }
        let ask = (value["ask"] as? [String: Any]).flatMap {
          try? JSONSerialization.data(withJSONObject: $0)
        }
        Task { @MainActor in
          guard let self else { return }
          self.board = heard(self.board)
          if let terms { self.adopt(terms) }
          if let isOld {
            self.stale = Label(
              text: isOld ? "サーバーが古い版です。pkill -f 'divterm-next serve' で、新しい版に替わります" : "")
          }
          let asked = ask.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
          if let asked { self.asked(asked) }
          if let open { self.openForPhone(isSpace: open.isSpace, near: open.near) }
        }
      },
      onEnd: { [weak self] in
        Task { @MainActor in
          // 古いつながりの終わりで、今のつながりを切らない
          guard let self, self.host === box.link else { return }
          self.host = nil
          try? await Task.sleep(for: .seconds(2))
          if self.host == nil { self.listen() }
        }
      })
    box.link = made
    host = made
    made.start()
    made.send(["desk": true])
    told = ""
    tellLayout()
  }

  /// サーバーに、並びを言う。iPhone が、同じ Space とタブで見られる。変わった時だけ送る。
  func tellLayout() {
    let places = desk.spaces.flatMap { space in
      // 同じ名前のタブが混ざらないよう、タブの行と同じに、番号を付ける
      space.tabs.enumerated().flatMap { at, tab in
        tab.tree.leaves.map { pane in
          [
            "pane": pane.text, "space": space.title.text,
            "tab": "\(at + 1) \(title(of: tab).text)",
          ]
        }
      }
    }
    let now = places.map { "\($0["pane"] ?? "")/\($0["space"] ?? "")/\($0["tab"] ?? "")" }
      .joined(separator: "\n")
    guard now != told, let host else { return }
    told = now
    host.send(["layout": places])
  }

  /// タブの名前は、中で `cd` すると変わる。並びが同じでも、ときどき言い直す。
  func watchLayout() {
    Task { @MainActor in
      while true {
        try? await Task.sleep(for: .seconds(3))
        tellLayout()
      }
    }
  }

  private nonisolated static func work(_ word: String?) -> Work {
    switch word {
    case "working": .working
    case "approval", "question", "plan": .waiting
    case "done": .done
    case "stopped": .stopped
    case "failed": .failed
    default: .idle
    }
  }

  /// 1 行を、最下部と一覧の書き換えに訳す。
  private nonisolated static func heard(_ value: [String: Any]) -> @Sendable (Board) -> Board {
    if let rows = value["panes"] as? [[String: Any]] {
      let pairs = rows.compactMap { row -> (PaneName, Work)? in
        guard let name = (row["inside"] as? String).flatMap(PaneName.init(text:)) else {
          return nil
        }
        return (name, work(row["status"] as? String))
      }
      let works = Dictionary(pairs) { first, _ in first }
      return { $0.with(works: works) }
    }
    if let usage = value["usage"] as? [String: Any] {
      let used = { (key: String) -> String in
        let part = (usage[key] as? [String: Any])?["used"] as? NSNumber
        return part.map { "\($0.intValue)%" } ?? "—"
      }
      let text = "C \(used("five_hour"))·\(used("seven_day"))"
      return { $0.with(usage: Label(text: text)) }
    }
    if let vitals = value["host"] as? [String: Any] {
      let number = { (key: String) in (vitals[key] as? NSNumber)?.intValue ?? 0 }
      let used = number("memUsed")
      let text = "CPU \(number("cpu"))%  MEM \(used / 10).\(used % 10)/\(number("memTotal") / 10)G"
      return { $0.with(vitals: Label(text: text)) }
    }
    if let phones = (value["phones"] as? NSNumber)?.intValue {
      return { $0.with(phones: Label(text: "iPhone \(phones)")) }
    }
    return { $0 }
  }

  /// 打つ先のペインのリポジトリに、作業ツリーを足し、その Space を開く。
  private func newWorktree() {
    guard let base = worktrees else {
      notify(Label(text: "設定に worktree-directory がありません"))
      return
    }
    guard let folder = (desk.tab?.focus).flatMap(Self.folder(of:)), let name = fresh() else {
      return
    }
    let seed = Serial(number: Int(Date().timeIntervalSince1970 * 1_000_000))
    let branch = suggestedBranch(seed: seed)
    Task.detached {
      let git = URL(fileURLWithPath: "/usr/bin/git")
      let root = Self.run(git, ["-C", folder, "rev-parse", "--show-toplevel"])
      guard root.status == 0, !root.out.isEmpty else {
        await MainActor.run { self.notify(Label(text: "ここは git のリポジトリではありません")) }
        return
      }
      let repository = Label(text: URL(fileURLWithPath: root.out).lastPathComponent)
      let path = checkout(base: base, repository: repository, branch: branch)
      let parent = URL(fileURLWithPath: path.text).deletingLastPathComponent()
      try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
      let made = Self.run(git, ["-C", root.out, "worktree", "add", "-b", branch.text, path.text])
      await MainActor.run {
        if made.status == 0 {
          self.handle(.newSpaceAt(directoryName(branch: branch), path, name))
        } else {
          self.notify(Label(text: "作業ツリーを作れません：\(made.err.prefix(120))"))
        }
      }
    }
  }

  /// まだ使っていない、ペインの名前。
  func fresh() -> PaneName? {
    count += 1
    let seconds = Int(Date().timeIntervalSince1970)
    return PaneName(text: "m\(String(seconds, radix: 36))-\(count)")
  }

  private func attach(_ name: PaneName) {
    let session = Session(name: name, socket: Self.socket(name))
    session.onEnd = { [weak self] in self?.ended(name) }
    session.view.font = Face.terminal(family: fontFamily, size: fontSize)
    session.onLink = { [weak self] link in self?.openLink(link, from: name) }
    sessions[name] = session
  }

  private func ended(_ name: PaneName) {
    sessions[name]?.stop()
    sessions[name] = nil
    handle(.ended(name))
    marks = marks.keeping(desk.panes)
  }

  private func spawn(_ name: PaneName, near: String?) {
    let cli = Self.cli
    let home = Self.home
    // 控えがあれば、再起動の後。プラグインのペインを、同じ入口で開き直す
    let launch = launches.removeValue(forKey: name) ?? relaunches()[name.text].flatMap(launch)
    // herdr の道具に見せるものは、設定で頼まれた時だけ渡す。親から来た分は、いつも消す
    let space = desk.spaces.first { $0.panes.contains(name) }
    // 作業ツリーの Space の 1 枚目は、そのフォルダで始める。ほかは、今いたフォルダ
    let own = space?.folder?.text
    let isFirst = space?.panes == [name]
    let folder = (isFirst ? own ?? near : near ?? own).map { URL(fileURLWithPath: $0) }
    let tab = space?.tabs.first { $0.tree.leaves.contains(name) }
    let herdr: [String: String] =
      manners.compat == .on
      ? [
        "DIVTERM_NEXT_HERDR": "1", "DIVTERM_NEXT_TAB": tab.map { "t\($0.id.number)" } ?? "",
        "DIVTERM_NEXT_SPACE": space.map { "s\($0.id.number)" } ?? "",
      ] : [:]
    let ours = ["DIVTERM_NEXT_HERDR", "DIVTERM_NEXT_TAB", "DIVTERM_NEXT_SPACE"]
    let inherited = ProcessInfo.processInfo.environment.filter {
      !ours.contains($0.key) && !$0.key.hasPrefix("HERDR_")
    }
    Task.detached {
      let process = Process()
      process.executableURL = cli
      process.arguments = ["spawn", name.text, "80", "24"] + (launch?.command ?? [])
      process.currentDirectoryURL = launch?.cwd ?? folder ?? home
      process.environment = inherited.merging(["HOME": home.path]) { $1 }
        .merging(launch?.env ?? [:]) { $1 }.merging(herdr) { $1 }
      let failed: String
      do {
        try process.run()
        process.waitUntilExit()
        failed = process.terminationStatus == 0 ? "" : "端末を始められません"
      } catch {
        failed = "divterm-next がありません。mac/install を走らせてください"
      }
      await MainActor.run {
        self.trouble = failed
        if failed.isEmpty {
          self.attach(name)
          if self.desk.tab?.focus == name { self.focusSoon(name) }
        } else {
          self.handle(.ended(name))
        }
        self.opened(name, failed: failed)
      }
    }
  }

  /// 画面に置かれてからでないと、打つ先にできない。
  private func focusSoon(_ name: PaneName) {
    Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(50))
      guard let view = self.sessions[name]?.view, let window = view.window else { return }
      window.makeFirstResponder(view)
    }
  }
}
