import AppKit
import Foundation

/// herdr のプラグイン（GitHub のタブなど）を、書き換えずに動かす。
/// 動かすのは、設定に書いたフォルダの、決まった命令だけ。

/// 答えを待っている、ペインを開く頼み。
struct Opening {
  let guest: NSNumber
  let id: Any
  var plugin = ""
  var entry = ""
}

/// プラグインのペインを、Mac の再起動の後に、同じ入口で開き直すための控え。
struct Relaunch: Codable {
  let plugin: String
  let entry: String
  let cwd: String?
  let env: [String: String]
}

/// 新しいペインで動かすもの。
struct Launch {
  let command: [String]
  let cwd: URL
  let env: [String: String]
}

extension Store {
  /// 設定に書いたフォルダの `herdr-plugin.toml` を読む。読めないものは、使わない。
  static func plugins(_ folders: [Label]) -> ([Plugin], [String]) {
    let read = folders.map { folder -> Result<Plugin, Refusal> in
      let path = folder.text.replacingOccurrences(of: "~", with: home.path)
      let said = run(cli, ["manifest", path])
      guard said.status == 0,
        let value = (try? JSONSerialization.jsonObject(with: Data(said.out.utf8)))
          as? [String: Any],
        let id = value["id"] as? String, let root = value["root"] as? String
      else {
        return .failure(Refusal(code: "plugin_not_found", message: "\(folder.text)：\(said.err)"))
      }
      let tables = { (key: String) in value[key] as? [[String: Any]] ?? [] }
      let words = { (table: [String: Any]) in
        (table["command"] as? [String] ?? []).map(Label.init(text:))
      }
      let named = { (table: [String: Any], key: String) in Label(text: table[key] as? String ?? "")
      }
      return .success(
        Plugin(
          id: Label(text: id), root: Label(text: root),
          deeds: tables("actions").map { Deed(id: named($0, "id"), command: words($0)) },
          entries: tables("panes").map {
            Entry(
              id: named($0, "id"), placement: $0["placement"] as? String == "tab" ? .tab : .split,
              command: words($0))
          },
          links: tables("links").map {
            LinkRule(pattern: named($0, "pattern"), deed: named($0, "action"))
          }))
    }
    let good = read.compactMap { try? $0.get() }
    let bad = read.compactMap { result -> String? in
      if case .failure(let refusal) = result { return refusal.message }
      return nil
    }
    return (good, bad)
  }

  /// 小さな命令を動かして、言ったことを受け取る。
  nonisolated static func run(_ program: URL, _ arguments: [String]) -> (
    status: Int32, out: String, err: String
  ) {
    let process = Process()
    let (out, err) = (Pipe(), Pipe())
    process.executableURL = program
    process.arguments = arguments
    let all = ProcessInfo.processInfo.environment
    process.environment = all.merging(all["DIVTERM_NEXT_HOME"].map { ["HOME": $0] } ?? [:]) { $1 }
    process.standardOutput = out
    process.standardError = err
    guard (try? process.run()) != nil else { return (-1, "", "動かせません") }
    let said = out.fileHandleForReading.readDataToEndOfFile()
    let failed = err.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    let text = { (data: Data) in
      String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return (process.terminationStatus, text(said), text(failed))
  }

  /// 道具に見せる環境。アプリを開いた所の環境変数は、選んだものだけを渡す。
  /// ソケットと命令は、必ず組で渡す。片方だけだと、道具は、残りを普段の herdr のもので補う。
  func toolEnv(space: SpaceID?, tab: TabID?, pane: PaneName?) -> [String: String] {
    let names = [
      "USER", "LOGNAME", "SHELL", "LANG", "TMPDIR", "SSH_AUTH_SOCK", "__CF_USER_TEXT_ENCODING",
    ]
    let all = ProcessInfo.processInfo.environment
    let chosen = all.filter { names.contains($0.key) || $0.key.hasPrefix("LC_") }
    let tools = Self.home.appendingPathComponent(".local/share/divterm-next/herdr")
    let path = (loginPath ?? all["PATH"] ?? "/usr/bin:/bin") + ":" + tools.path
    let places: [String: String?] = [
      "HERDR_WORKSPACE_ID": space.map { "s\($0.number)" },
      "HERDR_TAB_ID": tab.map { "t\($0.number)" },
      "HERDR_PANE_ID": pane?.text,
    ]
    let fixed = [
      "HOME": Self.home.path, "PATH": path, "HERDR_ENV": "1",
      "HERDR_SOCKET_PATH": Self.state.appendingPathComponent("herdr.sock").path,
      "HERDR_BIN_PATH": tools.appendingPathComponent("herdr").path,
    ]
    return chosen.merging(fixed) { $1 }.merging(places.compactMapValues { $0 }) { $1 }
  }

  /// プラグインだけに見せるもの。
  private func pluginEnv(_ plugin: Plugin, deed: String?, url: String?, context: [String: Any])
    -> [String: String]
  {
    let kept = Self.state.appendingPathComponent("scripts/plugins/\(plugin.id.text)")
    try? FileManager.default.createDirectory(
      at: kept, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let json = (try? JSONSerialization.data(withJSONObject: context)).map {
      String(decoding: $0, as: UTF8.self)
    }
    let optional: [String: String?] = [
      "HERDR_PLUGIN_ACTION_ID": deed, "HERDR_PLUGIN_CLICKED_URL": url,
      "HERDR_PLUGIN_CONTEXT_JSON": json,
    ]
    let fixed = [
      "HERDR_PLUGIN_ID": plugin.id.text, "HERDR_PLUGIN_ROOT": plugin.root.text,
      "HERDR_PLUGIN_STATE_DIR": kept.path,
      // 作りはしない。渡さないと、普段の置き場（~/.config/herdr）に落ちる書き方がある
      "HERDR_PLUGIN_CONFIG_DIR": Self.home.appendingPathComponent(
        ".config/divterm-next/plugins/\(plugin.id.text)"
      ).path,
    ]
    return fixed.merging(optional.compactMapValues { $0 }) { $1 }
  }

  /// 操作を動かす。答えるのは、起動できた時。終わりは待たない。
  func runDeed(_ name: Label, url: String?, from pane: PaneName?) -> Result<Void, Refusal> {
    guard manners.compat == .on else {
      return .failure(Refusal(code: "disabled", message: "設定に herdr-compat = true と書くと、動きます"))
    }
    let plugin: Plugin
    let deed: Deed
    switch manners.calling(name) {
    case .skip: return .success(())
    case .unknown:
      return .failure(Refusal(code: "plugin_action_not_found", message: "操作 \(name.text) はありません"))
    case .run(let found, let which): (plugin, deed) = (found, which)
    }
    guard running < 8 else {
      return .failure(Refusal(code: "busy", message: "プラグインの操作が、動きすぎています"))
    }
    // 頼んだ時に見ていた場所（リンクなら、押したペインの場所）
    let focus = pane ?? desk.tab?.focus
    let space =
      desk.spaces.first { space in focus.map(space.panes.contains) ?? false } ?? desk.space
    let tab =
      space?.tabs.first { tab in focus.map(tab.tree.leaves.contains) ?? false } ?? space?.tab
    let folder = focus.flatMap(Self.folder(of:))
    let context: [String: Any?] = [
      "workspace_id": space.map { "s\($0.id.number)" }, "workspace_cwd": folder,
      "tab_id": tab.map { "t\($0.id.number)" }, "focused_pane_id": focus?.text,
      "focused_pane_cwd": folder, "clicked_url": url,
    ]
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = deed.command.map(\.text)
    process.currentDirectoryURL = URL(fileURLWithPath: plugin.root.text)
    process.environment = toolEnv(space: space?.id, tab: tab?.id, pane: focus).merging(
      pluginEnv(
        plugin, deed: deed.id.text, url: url, context: context.compactMapValues { $0 })
    ) { $1 }
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    let noticed = notices
    process.terminationHandler = { done in
      let status = done.terminationStatus
      Task { @MainActor in
        self.running -= 1
        // 道具が自分で理由を出していたら、重ねない
        if status != 0, self.notices == noticed {
          self.notify(Label(text: "［プラグイン］ \(name.text) が失敗しました（\(status)）"))
        }
      }
    }
    do {
      try process.run()
    } catch {
      return .failure(Refusal(code: "plugin_action_failed", message: "操作を始められません"))
    }
    running += 1
    Task { @MainActor in
      try? await Task.sleep(for: .seconds(60))
      if process.isRunning { process.terminate() }
      try? await Task.sleep(for: .seconds(5))
      if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }
    return .success(())
  }

  /// プラグインのペインを開く。断る時は理由を返す。開けたら、後で答える。
  func openEntry(_ params: [String: Any], _ opening: Opening) -> Refusal? {
    let pluginID = params["plugin_id"] as? String ?? ""
    let entryID = params["entrypoint"] as? String ?? ""
    guard let plugin = manners.plugins.first(where: { $0.id.text == pluginID }) else {
      return Refusal(code: "plugin_not_found", message: "プラグイン \(pluginID) はありません")
    }
    guard let entry = plugin.entries.first(where: { $0.id.text == entryID }) else {
      return Refusal(code: "plugin_pane_not_found", message: "ペイン \(entryID) はありません")
    }
    let words: [String: Placement] = ["tab": .tab, "split": .split]
    let asked = params["placement"] as? String
    guard let placement = asked.map({ words[$0] }) ?? entry.placement else {
      return Refusal(code: "invalid_params", message: "placement は、tab か split です")
    }
    let attention: Attention = params["focus"] as? Bool == false ? .background : .focus
    let extra = (params["env"] as? [String: String] ?? [:]).filter { key, _ in
      key.range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) != nil
        && !key.hasPrefix("HERDR_") && !key.hasPrefix("DIVTERM_")
    }
    guard let name = fresh() else { return Refusal(code: "internal", message: "名前を作れません") }
    let event: DeskEvent
    switch placement {
    case .tab:
      guard params["target_pane_id"] == nil, params["direction"] == nil else {
        return Refusal(code: "invalid_params", message: "tab と、分ける先は、一緒に書けません")
      }
      let wanted = params["workspace_id"] as? String
      let space =
        wanted.map { wanted in desk.spaces.first { "s\($0.id.number)" == wanted } } ?? desk.space
      guard let space else {
        return Refusal(code: "workspace_not_found", message: "その Space はありません")
      }
      event = .openedTab(space.id, name, attention)
    case .split:
      let target =
        (params["target_pane_id"] as? String).map(PaneName.init(text:)) ?? desk.tab?.focus
      guard let target, desk.panes.contains(target) else {
        return Refusal(code: "pane_not_found", message: "分ける先のペインがありません")
      }
      let axis: Axis = params["direction"] as? String == "down" ? .stack : .side
      event = .openedSplit(target, axis, name, attention)
    }
    let relaunch = Relaunch(
      plugin: pluginID, entry: entryID, cwd: params["cwd"] as? String, env: extra)
    launches[name] = launch(relaunch)
    remember(name, relaunch)
    openings[name] = Opening(guest: opening.guest, id: opening.id, plugin: pluginID, entry: entryID)
    handle(event)
    return nil
  }

  /// 控えから、動かすものを作る。プラグインや入口がなくなっていれば、nil（ふつうのシェルで戻る）。
  func launch(_ relaunch: Relaunch) -> Launch? {
    guard manners.compat == .on,
      let plugin = manners.plugins.first(where: { $0.id.text == relaunch.plugin }),
      let entry = plugin.entries.first(where: { $0.id.text == relaunch.entry })
    else { return nil }
    return Launch(
      command: entry.command.map(\.text),
      cwd: URL(fileURLWithPath: relaunch.cwd ?? plugin.root.text),
      env: toolEnv(space: nil, tab: nil, pane: nil).merging(relaunch.env) { $1 }.merging(
        pluginEnv(plugin, deed: nil, url: nil, context: [:])
      ) { $1 })
  }

  private static var relaunchFile: URL { state.appendingPathComponent("plugin-panes.json") }

  /// 控えを読む。もうないペインの分は、捨てる。
  func relaunches() -> [String: Relaunch] {
    let read = try? JSONDecoder().decode(
      [String: Relaunch].self, from: Data(contentsOf: Self.relaunchFile))
    let names = Set(desk.panes.map(\.text))
    return (read ?? [:]).filter { names.contains($0.key) }
  }

  private func remember(_ name: PaneName, _ relaunch: Relaunch) {
    let all = relaunches().merging([name.text: relaunch]) { $1 }
    if let data = try? JSONEncoder().encode(all) {
      try? data.write(to: Self.relaunchFile, options: [.atomic])
      try? FileManager.default.setAttributes(
        [.posixPermissions: 0o600], ofItemAtPath: Self.relaunchFile.path)
    }
  }

  /// ペインを開く頼みに、答える。
  func opened(_ name: PaneName, failed: String) {
    guard let opening = openings.removeValue(forKey: name) else { return }
    let found = desk.spaces.lazy.flatMap { space in
      space.tabs.filter { $0.tree.leaves.contains(name) }.map { (space, $0) }
    }
    guard failed.isEmpty, let (space, tab) = found.first else {
      answer(opening.guest, opening.id, refuse("plugin_pane_open_failed", "ペインを開けません"))
      return
    }
    answer(
      opening.guest, opening.id,
      .success([
        "type": "plugin_pane_opened",
        "plugin_pane": [
          "plugin_id": opening.plugin, "entrypoint": opening.entry,
          "pane": paneInfo(space, tab, name),
        ] as [String: Any],
      ]))
  }

  /// リンクを押した。式に合うプラグインがあれば、その操作を動かす。なければ、ブラウザで開く。
  func openLink(_ link: String, from pane: PaneName) {
    let isPlain =
      link.utf8.count <= 8192
      && !link.unicodeScalars.contains {
        $0.properties.generalCategory == .control
      }
    let rules = manners.plugins.flatMap { plugin in plugin.links.map { (plugin, $0) } }
    let found = rules.first { _, rule in
      isPlain && link.range(of: rule.pattern.text, options: .regularExpression) != nil
    }
    if manners.compat == .on, let (plugin, rule) = found {
      let name = Label(text: "\(plugin.id.text).\(rule.deed.text)")
      if case .success = runDeed(name, url: link, from: pane) { return }
    }
    if let url = URL(string: link) { NSWorkspace.shared.open(url) }
  }

  /// タブの行の右端に出す文を、60 秒おきに作り直す。
  func watchStatus() {
    Task { @MainActor in
      while true {
        if manners.compat == .on, let line = manners.status?.text {
          let env = toolEnv(space: desk.space?.id, tab: desk.tab?.id, pane: desk.tab?.focus)
            .merging(
              [
                "HERDR_ACTIVE_WORKSPACE_ID": desk.space.map { "s\($0.id.number)" } ?? "",
                // この命令には、控えの置き場が渡らない。普段の置き場（~/.local/state）に落とさない
                "XDG_STATE_HOME": Self.state.appendingPathComponent("scripts").path,
              ]) { $1 }
          let said = await Task.detached { Self.shell(line, env: env) }.value
          status = Label(text: said)
        } else {
          status = Label(text: "")
        }
        try? await Task.sleep(for: .seconds(60))
      }
    }
  }

  /// 30 秒で止める。出すのは、最初の 1 行。
  private nonisolated static func shell(_ line: String, env: [String: String]) -> String {
    let process = Process()
    let out = Pipe()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", line]
    process.environment = env
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = out
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return "" }
    DispatchQueue.global().asyncAfter(deadline: .now() + 30) {
      if process.isRunning { process.terminate() }
    }
    let said = out.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    let text = String(decoding: said, as: UTF8.self)
    return String(text.split(whereSeparator: \.isNewline).first ?? "").prefix(120).description
  }
}
