import Foundation

/// herdr の道具（`vn`・GitHub のプラグイン）の頼みに、今の並びで答える。形は、本物の herdr に合わせる。
/// 何をするかは `reduce` が決める。ここは、言葉を訳すだけ。

struct Refusal: Error {
  let code: String
  let message: String
}

typealias Answer = Result<[String: Any], Refusal>

func refuse(_ code: String, _ message: String) -> Answer {
  .failure(Refusal(code: code, message: message))
}

private let fine: Answer = .success(["type": "ok"])

extension Store {
  /// サーバーが回してきた頼みに答える。必ず、1 行返す。
  func asked(_ ask: [String: Any]) {
    guard let guest = ask["guest"] as? NSNumber else { return }
    let request = ask["request"] as? [String: Any]
    let id = request?["id"] ?? NSNull()
    let method = request?["method"] as? String ?? ""
    let params = request?["params"] as? [String: Any] ?? [:]
    // ペインを開く頼みは、開けてから答える
    if method == "plugin.pane.open", manners.compat == .on {
      if let refusal = openEntry(params, Opening(guest: guest, id: id)) {
        answer(guest, id, .failure(refusal))
      }
      return
    }
    let answer: Answer =
      request.map { _ in serve(method, params) } ?? refuse("invalid_request", "読めない頼みです")
    self.answer(guest, id, answer)
  }

  func answer(_ guest: NSNumber, _ id: Any, _ answer: Answer) {
    let line: [String: Any]
    switch answer {
    case .success(let result):
      line = ["id": id, "result": result]
    case .failure(let refusal):
      line = [
        "id": id,
        "error": ["code": refusal.code, "message": String(refusal.message.prefix(200))],
      ]
    }
    reply(["reply": ["guest": guest, "line": line]])
  }

  private func serve(_ method: String, _ params: [String: Any]) -> Answer {
    guard manners.compat == .on else {
      return refuse("disabled", "DivTerm の設定に herdr-compat = true と書くと、答えます")
    }
    switch method {
    case "pane.list":
      return spaces(in: params).map { spaces in
        let infos = spaces.flatMap { space in
          space.tabs.flatMap { tab in tab.tree.leaves.map { paneInfo(space, tab, $0) } }
        }
        return ["type": "pane_list", "panes": infos]
      }
    case "pane.get":
      return place(in: params).map { ["type": "pane_info", "pane": paneInfo($0.0, $0.1, $0.2)] }
    case "pane.close", "plugin.pane.close":
      return place(in: params).map { found in
        handle(.closed(found.2))
        return method == "pane.close"
          ? ["type": "ok"] : ["type": "plugin_pane_closed", "pane_id": found.2.text]
      }
    case "pane.report_metadata":
      return place(in: params).map { found in
        mark(pane: found.2, Self.marks(params))
        return ["type": "ok"]
      }
    case "pane.input.set":
      // 右クリックの行き先は、まだ替えられない。断ると `vn` が毎回知らせを出すので、受けるだけにする
      let word = params["right_click"] as? String
      guard word == "pane" || word == "herdr" else {
        return refuse("invalid_params", "right_click は、pane か herdr です")
      }
      return place(in: params).map { _ in ["type": "ok"] }
    case "pane.focus_direction":
      return toward(params).flatMap { toward in
        place(in: params).map { found in
          let next = found.1.tree.neighbor(of: found.2, toward)
          handle(.focusToward(found.2, toward))
          return [
            "type": "pane_focus_direction",
            "focus": [
              "changed": next != nil, "reason": next == nil ? "no_neighbor" : NSNull(),
              "source_pane_id": found.2.text, "focused_pane_id": (next ?? found.2).text,
            ] as [String: Any],
          ]
        }
      }
    case "pane.resize":
      let amount = (params["amount"] as? NSNumber)?.doubleValue
      // 本物の命令は、f32 で送ってくる
      guard amount.map({ abs($0 - 0.05) < 1e-6 }) ?? true else {
        return refuse("invalid_params", "amount は、0.05 だけです")
      }
      return toward(params).flatMap { toward in
        place(in: params).map { found in
          let before = desk
          handle(.resized(found.2, toward))
          let changed = before != desk
          return [
            "type": "pane_resize",
            "resize": [
              "changed": changed, "reason": changed ? NSNull() : "unchanged",
              "pane_id": found.2.text,
            ] as [String: Any],
          ]
        }
      }
    // `claude` に入れてある herdr のフック。状態は、DivTerm のプラグインが知らせる。会話の番号は、記録しない
    case "pane.report_agent_session":
      return fine
    case "tab.list":
      return spaces(in: params).map { ["type": "tab_list", "tabs": tabInfos($0)] }
    case "tab.focus":
      return tab(in: params).map { id in
        handle(.shownTab(id))
        return tabInfo(id)
      }
    case "tab.rename":
      return tab(in: params).map { id in
        handle(.renamedTab(id, named(Label(text: params["label"] as? String ?? ""))))
        return tabInfo(id)
      }
    case "tab.move":
      return tab(in: params).flatMap { id in
        let home = desk.spaces.first { $0.tabs.contains { $0.id == id } }
        let index = (params["insert_index"] as? NSNumber)?.intValue
        guard let home, let slot = index.flatMap(Slot.init(index:)), slot.index <= home.tabs.count
        else { return refuse("invalid_params", "insert_index が、並びの外です") }
        handle(.movedTab(id, slot))
        let moved = desk.spaces.filter { $0.id == home.id }
        return .success(["type": "tab_list", "tabs": tabInfos(moved)])
      }
    case "workspace.list":
      let infos = desk.spaces.enumerated().map { at, space -> [String: Any] in
        [
          "workspace_id": "s\(space.id.number)", "number": at + 1, "label": space.name.text,
          "focused": space.id == desk.front, "pane_count": space.panes.count,
          "tab_count": space.tabs.count,
          "active_tab_id": space.tab.map { "t\($0.id.number)" as Any } ?? NSNull(),
          "agent_status": status(space.panes), "tokens": tokens(marks.spaces[space.id]),
        ]
      }
      return .success(["type": "workspace_list", "workspaces": infos])
    case "workspace.report_metadata":
      let name = params["workspace_id"] as? String ?? ""
      guard let space = desk.spaces.first(where: { "s\($0.id.number)" == name }) else {
        return refuse("workspace_not_found", "その Space はありません")
      }
      mark(space: space.id, Self.marks(params))
      return fine
    case "notification.show":
      let title = Self.plain(params["title"] as? String ?? "", limit: 80)
      guard !title.isEmpty else { return refuse("invalid_params", "title がありません") }
      let body = Self.plain(params["body"] as? String ?? "", limit: 240)
      notify(Label(text: body.isEmpty ? title : "\(title)：\(body)"))
      return .success(["type": "notification_show", "shown": true, "reason": "shown"])
    case "plugin.action.invoke":
      let action = params["action_id"] as? String ?? ""
      let name = (params["plugin_id"] as? String).map { "\($0).\(action)" } ?? action
      return runDeed(Label(text: name), url: nil, from: nil).map { ["type": "ok"] }
    case "plugin.pane.focus":
      return place(in: params).map { found in
        handle(.shownPane(found.2))
        return [
          "type": "plugin_pane_focused",
          "plugin_pane": ["pane": paneInfo(found.0, found.1, found.2)],
        ]
      }
    default:
      return refuse("unknown_method", "知らない頼みです")
    }
  }

  /// 書いていなければ、全部の Space。
  func spaces(in params: [String: Any]) -> Result<[Space], Refusal> {
    guard let name = params["workspace_id"] as? String else { return .success(desk.spaces) }
    let found = desk.spaces.filter { "s\($0.id.number)" == name }
    return found.isEmpty
      ? .failure(Refusal(code: "workspace_not_found", message: "その Space はありません"))
      : .success(found)
  }

  /// 書いていなければ、打つ先のペイン。
  func place(in params: [String: Any]) -> Result<(Space, Tab, PaneName), Refusal> {
    let name = (params["pane_id"] as? String).map(PaneName.init(text:)) ?? desk.tab?.focus
    let found = desk.spaces.lazy.flatMap { space in
      space.tabs.compactMap { tab in
        name.flatMap { name in tab.tree.leaves.contains(name) ? (space, tab, name) : nil }
      }
    }
    return found.first.map { .success($0) }
      ?? .failure(Refusal(code: "pane_not_found", message: "そのペインはありません"))
  }

  func tab(in params: [String: Any]) -> Result<TabID, Refusal> {
    let name = params["tab_id"] as? String ?? ""
    let found = desk.spaces.flatMap(\.tabs).first { "t\($0.id.number)" == name }
    return found.map { .success($0.id) }
      ?? .failure(Refusal(code: "tab_not_found", message: "そのタブはありません"))
  }

  func toward(_ params: [String: Any]) -> Result<Toward, Refusal> {
    (params["direction"] as? String).flatMap(Toward.init(name:)).map { .success($0) }
      ?? .failure(Refusal(code: "invalid_params", message: "direction が要ります"))
  }

  func tokens(_ marks: [Label: Label]?) -> [String: String] {
    Dictionary(uniqueKeysWithValues: (marks ?? [:]).map { ($0.key.text, $0.value.text) })
  }

  /// 人の対応が要るものを先に見せる。
  func status(_ panes: [PaneName]) -> String {
    let works = panes.compactMap { board.works[$0] }
    if works.contains(.waiting) { return "blocked" }
    if works.contains(.working) { return "working" }
    return works.isEmpty ? "unknown" : "idle"
  }

  func paneInfo(_ space: Space, _ tab: Tab, _ name: PaneName) -> [String: Any] {
    let isSeen = space.id == desk.front && space.front == .tab(tab.id) && tab.focus == name
    let folder = Self.folder(of: name).map { $0 as Any } ?? NSNull()
    return [
      "pane_id": name.text, "terminal_id": name.text, "tab_id": "t\(tab.id.number)",
      "workspace_id": "s\(space.id.number)", "focused": isSeen, "cwd": folder,
      "foreground_cwd": folder, "label": NSNull(),
      "title": sessions[name].map { $0.program.text as Any } ?? NSNull(),
      "agent_status": status([name]), "tokens": tokens(marks.panes[name]), "revision": 0,
    ]
  }

  func tabInfos(_ spaces: [Space]) -> [[String: Any]] {
    spaces.flatMap { space in
      space.tabs.enumerated().map { at, tab -> [String: Any] in
        [
          "tab_id": "t\(tab.id.number)", "workspace_id": "s\(space.id.number)", "number": at + 1,
          "label": title(of: tab).text,
          "focused": space.id == desk.front && space.front == .tab(tab.id),
          "pane_count": tab.tree.leaves.count, "agent_status": status(tab.tree.leaves),
        ]
      }
    }
  }

  func tabInfo(_ id: TabID) -> [String: Any] {
    let found = tabInfos(desk.spaces).first { $0["tab_id"] as? String == "t\(id.number)" }
    return ["type": "tab_info", "tab": found.map { $0 as Any } ?? NSNull()]
  }

  /// 印の付け外し。値が null なら、外す。
  private static func marks(_ params: [String: Any]) -> [Mark] {
    (params["tokens"] as? [String: Any] ?? [:]).map { key, value in
      Mark(key: Label(text: key), value: (value as? String).map(Label.init(text:)))
    }
  }

  /// 知らせの文から、制御文字と、字の向きを変える字を除く。
  private static func plain(_ text: String, limit: Int) -> String {
    let turns: Set<Unicode.Scalar> = [
      "\u{61c}", "\u{200e}", "\u{200f}", "\u{202a}", "\u{202b}", "\u{202c}", "\u{202d}", "\u{202e}",
      "\u{2066}", "\u{2067}", "\u{2068}", "\u{2069}",
    ]
    let words = text.split(whereSeparator: \.isWhitespace).map { word in
      String(
        String.UnicodeScalarView(
          word.unicodeScalars.filter {
            !turns.contains($0) && $0.properties.generalCategory != .control
          }))
    }
    return String(words.filter { !$0.isEmpty }.joined(separator: " ").prefix(limit))
  }
}
