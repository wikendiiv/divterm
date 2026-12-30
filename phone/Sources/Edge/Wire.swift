import Foundation

/// 行の JSON と、型の付いた出来事の間を訳す。
enum Wire {
  private typealias Dict = [String: Any]

  private static func json(_ text: String) -> Any? {
    try? JSONSerialization.jsonObject(with: Data(text.utf8))
  }

  private static func line(_ value: Dict) -> String {
    let data = try? JSONSerialization.data(withJSONObject: value)
    return data.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
  }

  private static func number(_ value: Any?) -> UInt64? {
    (value as? NSNumber)?.uint64Value
  }

  static func hello(_ pairing: Pairing) -> String {
    line(["hello": ["token": pairing.token, "form": 1]])
  }

  static func watch(_ pane: PaneID) -> String {
    line(["watch": pane.number])
  }

  static func say(_ pane: PaneID, talk: TalkKey, id: SayID, text: String) -> String {
    let say: Dict = ["talk": talk.text, "id": id.text, "text": text]
    return line(["say": ["pane": pane.number, "say": say]])
  }

  static func stop(_ pane: PaneID, talk: TalkKey, turn: TurnNumber) -> String {
    line(["stop": ["pane": pane.number, "talk": talk.text, "turn": turn.number]])
  }

  static func forget(_ pane: PaneID, id: SayID) -> String {
    line(["forget": ["pane": pane.number, "forget": ["id": id.text]]])
  }

  static func retry(_ pane: PaneID, talk: TalkKey, id: SayID) -> String {
    line(["retry": ["pane": pane.number, "retry": ["talk": talk.text, "id": id.text]]])
  }

  static func deny(_ pane: PaneID, ask: AskID) -> String {
    line(["answer": ["pane": pane.number, "answer": ["id": ask.text, "allow": false]]])
  }

  static func allow(_ pane: PaneID, ask: AskID, picks: [[String]]) -> String {
    // 計画を承認した後は、ふつうのモードに戻す。言わないと、計画に入る前のモードになる
    let answer: Dict = ["id": ask.text, "allow": true, "picks": picks, "mode": "default"]
    return line(["answer": ["pane": pane.number, "answer": answer]])
  }

  /// 端末を閉じる。中のプログラムも終わる。
  static func close(_ pane: PaneID) -> String {
    line(["close": pane.number])
  }

  /// 新しい端末を頼む。`near` は、今見ているペイン。
  static func open(near: PaneID?, isSpace: Bool) -> String {
    let reach = isSpace ? "space" : "tab"
    guard let near else { return line(["open": ["reach": reach]]) }
    return line(["open": ["reach": reach, "near": near.number]])
  }

  static func key(_ pane: PaneID, _ bytes: Bytes) -> String {
    line(["key": ["pane": pane.number, "data": bytes.data.base64EncodedString()]])
  }

  private static func size(_ value: Any?) -> TermSize? {
    guard let pair = value as? [NSNumber], pair.count == 2 else { return nil }
    return TermSize(cols: pair[0].intValue, rows: pair[1].intValue)
  }

  private static func bytes(_ value: Any?) -> Bytes? {
    (value as? String).flatMap { Data(base64Encoded: $0) }.map(Bytes.init)
  }

  static func events(_ text: String) -> [Event] {
    guard let value = json(text) as? Dict else { return [] }
    if let hello = value["hello"] as? Dict {
      return [.hello(grant(hello["grant"] as? String))]
    }
    if let panes = value["panes"] as? [Dict] {
      return [.panes(panes.compactMap(pane))]
    }
    if let chat = value["chat"] as? Dict, let pane = number(chat["pane"]) {
      let whole: Whole = (chat["whole"] as? Bool) == true ? .fresh : .more
      let items = (chat["items"] as? [Dict] ?? []).compactMap(item)
      let ending = (chat["tail"] as? Dict).flatMap(tail).map(Ending.known) ?? .unknown
      return [.chat(PaneID(number: pane), whole, items, ending)]
    }
    if let screen = value["screen"] as? Dict, let pane = number(screen["pane"]),
      let size = size(screen["size"])
    {
      let past = bytes(screen["data"]) ?? Bytes(data: Data())
      return [.screen(PaneID(number: pane), size, past)]
    }
    if let out = value["out"] as? Dict, let pane = number(out["pane"]),
      let data = bytes(out["data"])
    {
      return [.output(PaneID(number: pane), data)]
    }
    if let sized = value["size"] as? Dict, let pane = number(sized["pane"]),
      let size = size(sized["size"])
    {
      return [.sized(PaneID(number: pane), size)]
    }
    if let usage = value["usage"] as? Dict {
      return [.usage(self.usage(usage))]
    }
    if let host = value["host"] as? Dict {
      return [.vitals(vitals(host))]
    }
    return []
  }

  private static func vitals(_ value: Dict) -> Vitals {
    guard let cpu = (value["cpu"] as? NSNumber)?.intValue, let percent = Percent(cpu),
      let used = (value["memUsed"] as? NSNumber)?.intValue,
      let total = (value["memTotal"] as? NSNumber)?.intValue
    else { return .unknown }
    return .known(cpu: percent, used: Tenths(count: used), total: Tenths(count: total))
  }

  private static func grant(_ word: String?) -> Grant {
    switch word {
    case "allow": .allow
    case "type": .type
    default: .read
    }
  }

  private static func status(_ word: String?) -> Status {
    switch word {
    case "working": .working
    case "approval": .approval
    case "question": .question
    case "plan": .plan
    case "done": .done
    case "stopped": .stopped
    case "failed": .failed
    default: .idle
    }
  }

  private static func label(_ value: Any?) -> Label {
    Label(text: value as? String ?? "")
  }

  private static func pane(_ value: Dict) -> Pane? {
    guard let id = number(value["id"]) else { return nil }
    return Pane(
      id: PaneID(number: id), space: label(value["space"]), tab: label(value["tab"]),
      label: label(value["label"]), status: status(value["status"] as? String),
      asks: (value["asks"] as? [Dict] ?? []).compactMap(ask),
      face: size(value["size"]).map(Face.term) ?? .agent,
      host: ((value["name"] ?? value["inside"]) as? String).map(Label.init(text:)))
  }

  private static func ask(_ value: Dict) -> Ask? {
    guard let id = value["id"] as? String, let kind = value["kind"] as? String else { return nil }
    let input = (value["input"] as? String).flatMap(json) as? Dict ?? [:]
    let allowable: Allowable = (value["canAllow"] as? Bool) == false ? .no : .yes
    let body: AskBody
    switch kind {
    case "question":
      body = .question((input["questions"] as? [Dict] ?? []).map(question))
    case "plan":
      body = .plan(label(input["plan"]))
    default:
      body = .permit(tool: label(value["name"]), command: Label(text: summary(input, whole: true)))
    }
    return Ask(id: AskID(text: id), body: body, allowable: allowable)
  }

  private static func question(_ value: Dict) -> Question {
    let choices = (value["options"] as? [Dict] ?? []).map {
      Choice(label: label($0["label"]), detail: label($0["description"]))
    }
    let many: Many = (value["multiSelect"] as? Bool) == true ? .many : .one
    return Question(
      header: label(value["header"]), text: label(value["question"]), choices: choices, many: many)
  }

  private static let keys = [
    "command", "file_path", "pattern", "path", "url", "query", "description", "prompt", "skill",
  ]

  /// 道具の入力から、1 行で見せるもの。
  private static func summary(_ input: Dict, whole: Bool) -> String {
    let found = keys.lazy.compactMap { input[$0] as? String }.first
    if let found { return found }
    return whole && !input.isEmpty ? line(input) : ""
  }

  private static let mostDiff = 8

  private static func diff(_ input: Dict) -> [DiffLine] {
    guard let old = input["old_string"] as? String, let new = input["new_string"] as? String
    else { return [] }
    let removed = old.split(separator: "\n").prefix(mostDiff).map {
      DiffLine.removed(Label(text: String($0)))
    }
    let added = new.split(separator: "\n").prefix(mostDiff).map {
      DiffLine.added(Label(text: String($0)))
    }
    return removed + added
  }

  private static func item(_ value: Dict) -> Item? {
    let text = label(value["text"])
    switch value["kind"] as? String {
    case "text":
      return (value["role"] as? String) == "user" ? .mine(text) : .text(text)
    case "tool":
      let input = (value["input"] as? String).flatMap(json) as? Dict ?? [:]
      return .tool(
        id: label(value["id"]), name: label(value["name"]),
        summary: Label(text: summary(input, whole: false)), diff: diff(input))
    case "result":
      let outcome: Outcome = (value["isError"] as? Bool) == true ? .failed : .fine
      return .result(id: label(value["id"]), outcome: outcome)
    default:
      return nil
    }
  }

  private static func live(_ value: Dict) -> Live? {
    switch value["kind"] as? String {
    case "text": return .text(label(value["text"]))
    case "tool": return .tool(id: label(value["id"]), name: label(value["name"]))
    case "thinking": return .thinking
    case "say":
      guard let id = value["id"] as? String else { return nil }
      let state: SayState
      switch value["state"] as? String {
      case "handed": state = .handed
      case "dropped": state = .dropped
      default: state = .waiting
      }
      return .say(Say(id: SayID(text: id), text: label(value["text"]), state: state))
    default: return nil
    }
  }

  private static func tail(_ value: Dict) -> Tail? {
    guard let talk = value["talk"] as? String else { return nil }
    let running = number(value["turn"]).map { Running.turn(TurnNumber(number: $0)) } ?? .no
    let parts = (value["live"] as? [Dict] ?? []).compactMap(live)
    return Tail(live: parts, talk: TalkKey(text: talk), running: running)
  }

  private static func window(_ value: Any?) -> Window? {
    guard let value = value as? Dict, let used = (value["used"] as? NSNumber)?.intValue,
      let percent = Percent(used)
    else { return nil }
    let resets = (value["resets"] as? NSNumber)?.int64Value
    return Window(used: percent, reset: resets.map { .at(Moment(millis: $0)) } ?? .unknown)
  }

  private static func usage(_ value: Dict) -> Usage {
    guard let five = window(value["five_hour"]), let week = window(value["seven_day"])
    else { return .unknown }
    return .known(fiveHour: five, week: week)
  }
}
