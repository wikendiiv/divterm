/// アプリの状態。画面は、これだけを見て描く。

enum Status: Sendable {
  case working, approval, question, plan, done, stopped, failed, idle
}

enum Grant: Sendable {
  case read, type, allow
}

enum Allowable: Sendable {
  case yes, no
}

enum Many: Sendable {
  case one, many
}

struct Choice: Hashable, Sendable {
  let label: Label
  let detail: Label
}

struct Question: Hashable, Sendable {
  let header: Label
  let text: Label
  let choices: [Choice]
  let many: Many
}

enum AskBody: Hashable, Sendable {
  case permit(tool: Label, command: Label)
  case question([Question])
  case plan(Label)
}

struct Ask: Hashable, Sendable, Identifiable {
  let id: AskID
  let body: AskBody
  let allowable: Allowable
}

/// ペインの中身。`claude` の会話か、端末か。
enum Face: Hashable, Sendable {
  case agent
  case term(TermSize)
}

/// 端末に描くこと。
enum Draw: Hashable, Sendable {
  /// 消して、これまでの出力を流し直す。
  case fresh(TermSize, Bytes)
  case more(Bytes)
  case sized(TermSize)
}

struct Pane: Hashable, Sendable, Identifiable {
  let id: PaneID
  let space: Label
  let tab: Label
  let label: Label
  let status: Status
  let asks: [Ask]
  let face: Face
  /// 端末なら、その名前。`claude` なら、動いている端末の名前。
  let host: Label?
}

enum DiffLine: Hashable, Sendable {
  case added(Label)
  case removed(Label)
}

enum Outcome: Sendable {
  case fine, failed
}

enum Item: Hashable, Sendable {
  case mine(Label)
  case text(Label)
  case tool(id: Label, name: Label, summary: Label, diff: [DiffLine])
  case result(id: Label, outcome: Outcome)
}

enum SayState: Sendable {
  case waiting, handed, dropped
}

struct Say: Hashable, Sendable {
  let id: SayID
  let text: Label
  let state: SayState
}

enum Live: Hashable, Sendable {
  case text(Label)
  case tool(id: Label, name: Label)
  case thinking
  case say(Say)
}

enum Running: Hashable, Sendable {
  case no
  case turn(TurnNumber)
}

struct Tail: Hashable, Sendable {
  let live: [Live]
  let talk: TalkKey
  let running: Running
}

enum Ending: Hashable, Sendable {
  case unknown
  case known(Tail)
}

struct Chat: Hashable, Sendable {
  let items: [Item]
  let ending: Ending
  static let empty = Chat(items: [], ending: .unknown)
}

enum Whole: Sendable {
  case fresh, more
}

enum LinkState: Sendable {
  case unpaired, connecting, online, offline
}

enum Reset: Hashable, Sendable {
  case unknown
  case at(Moment)
}

struct Window: Hashable, Sendable {
  let used: Percent
  let reset: Reset
}

enum Usage: Hashable, Sendable {
  case unknown
  case known(fiveHour: Window, week: Window)
}

enum Vitals: Hashable, Sendable {
  case unknown
  case known(cpu: Percent, used: Tenths, total: Tenths)
}

enum Current: Hashable, Sendable {
  case none
  case pane(PaneID)
}

/// 見ている段。Space の一覧 → その Space のタブ → ペイン。
enum Place: Hashable, Sendable {
  case spaces
  case tabs(Label)
  case pane
}

/// Mac の 1 つのペイン。端末と、その中で動く `claude` を、1 つに数える。
struct Slot: Hashable, Sendable, Identifiable {
  /// 置き場を決めるほう。端末があれば端末。
  let anchor: Pane
  let term: Pane?
  let agent: Pane?

  var id: PaneID { anchor.id }
  /// 開いた時に見せるほう。`claude` がいれば、会話。
  var front: Pane { agent ?? anchor }
  var space: Label { anchor.space }
  var tab: Label { anchor.tab }
}

/// 次に打つ 1 字に効かせる鍵。
enum Armed: Hashable, Sendable {
  case none
  case control
  case option
  case command
}

struct Model: Sendable {
  let link: LinkState
  let grant: Grant
  let panes: [Pane]
  let current: Current
  let chat: Chat
  let place: Place
  let usage: Usage
  let vitals: Vitals

  static let start = Model(
    link: .unpaired, grant: .read, panes: [], current: .none, chat: .empty, place: .pane,
    usage: .unknown, vitals: .unknown)
}

/// 並びの、前か後ろか。
enum Way: Hashable, Sendable {
  case back
  case ahead
}

enum Event: Sendable {
  case linked(LinkState)
  case hello(Grant)
  case panes([Pane])
  case chat(PaneID, Whole, [Item], Ending)
  case usage(Usage)
  case vitals(Vitals)
  case screen(PaneID, TermSize, Bytes)
  case output(PaneID, Bytes)
  case sized(PaneID, TermSize)
  case opened(PaneID)
  case backed
  case pickedSpace(Label)
}

enum Effect: Hashable, Sendable {
  case watch(PaneID)
  case draw(Draw)
}

extension Status {
  /// すぐに人の答えが要る。
  var needsAnswer: Allowable {
    switch self {
    case .approval, .question, .plan: .yes
    case .working, .done, .stopped, .failed, .idle: .no
    }
  }
}

extension Model {
  var pane: Pane? {
    switch current {
    case .none: nil
    case .pane(let id): panes.first { $0.id == id }
    }
  }

  var attention: [Pane] { panes.filter { $0.status.needsAnswer == .yes } }

  /// 端末と、その中の `claude` を、1 つにまとめた並び。
  var slots: [Slot] {
    let agents = panes.filter { $0.face == .agent }
    let terms = panes.filter { $0.face != .agent }
    let housed = terms.map { term in
      Slot(
        anchor: term, term: term,
        agent: agents.first { $0.host != nil && $0.host == term.host })
    }
    let loose = agents.filter { agent in
      !terms.contains { $0.host != nil && $0.host == agent.host }
    }
    return housed + loose.map { Slot(anchor: $0, term: nil, agent: $0) }
  }

  /// 今見ているペインの入っている、Mac のペイン。
  var slot: Slot? {
    guard let pane else { return nil }
    return slots.first { $0.term?.id == pane.id || $0.agent?.id == pane.id }
  }

  var spaces: [Label] {
    slots.reduce(into: [Label]()) { found, slot in
      if !found.contains(slot.space) { found.append(slot.space) }
    }
  }

  func tabs(in space: Label) -> [Label] {
    slots.filter { $0.space == space }.reduce(into: [Label]()) { found, slot in
      if !found.contains(slot.tab) { found.append(slot.tab) }
    }
  }

  func slots(in space: Label, tab: Label) -> [Slot] {
    slots.filter { $0.space == space && $0.tab == tab }
  }

  /// 下の点に並べるペイン。同じタブの中。
  var siblings: [Slot] {
    guard let slot else { return [] }
    return slots(in: slot.space, tab: slot.tab)
  }

  /// 今のペインから、並びの前か後ろへ。端なら、動かない。
  func neighbor(_ way: Way) -> Slot? {
    let same = siblings
    guard let at = same.firstIndex(where: { $0.id == slot?.id }) else { return nil }
    switch way {
    case .back: return at > 0 ? same[at - 1] : nil
    case .ahead: return at < same.count - 1 ? same[at + 1] : nil
    }
  }

  func with(
    link: LinkState? = nil, grant: Grant? = nil, panes: [Pane]? = nil, current: Current? = nil,
    chat: Chat? = nil, place: Place? = nil, usage: Usage? = nil, vitals: Vitals? = nil
  ) -> Model {
    Model(
      link: link ?? self.link, grant: grant ?? self.grant, panes: panes ?? self.panes,
      current: current ?? self.current, chat: chat ?? self.chat, place: place ?? self.place,
      usage: usage ?? self.usage, vitals: vitals ?? self.vitals)
  }
}

private func watching(_ current: Current) -> [Effect] {
  switch current {
  case .none: []
  case .pane(let id): [.watch(id)]
  }
}

/// 状態を受けて、次の状態と、サーバーに頼むことを返す。
func reduce(_ model: Model, _ event: Event) -> (Model, [Effect]) {
  switch event {
  case .linked(let link):
    return (model.with(link: link), [])
  case .hello(let grant):
    // つなぎ直した後は、サーバーが、どのペインを見ていたかを覚えていない
    return (model.with(link: .online, grant: grant), watching(model.current))
  case .panes(let panes):
    let listed = model.with(panes: panes)
    // 見ている端末の中で `claude` が始まったら、会話の画面に替える。端末は、点で隣に残る
    if let now = listed.pane, case .term = now.face, let host = now.host,
      let agent = panes.first(where: { $0.face == .agent && $0.host == host }),
      !model.panes.contains(where: { $0.id == agent.id })
    {
      return (listed.with(current: .pane(agent.id), chat: .empty), [.watch(agent.id)])
    }
    if listed.pane != nil { return (listed, []) }
    // 見ていた `claude` が終わった。動いていた端末が残っていれば、そこを見せる
    if let host = model.pane?.host, let term = panes.first(where: { $0.host == host }) {
      return (listed.with(current: .pane(term.id), chat: .empty), [.watch(term.id)])
    }
    // 見ていたペインが閉じた。待っているものを先に出す
    guard let first = listed.attention.first ?? panes.first else {
      return (listed.with(current: Current.none, chat: .empty), [])
    }
    return (listed.with(current: .pane(first.id), chat: .empty), [.watch(first.id)])
  case .chat(let pane, let whole, let items, let ending):
    guard model.current == .pane(pane) else { return (model, []) }
    let before: [Item]
    switch whole {
    case .fresh: before = []
    case .more: before = model.chat.items
    }
    let kept: Ending
    switch ending {
    case .unknown: kept = model.chat.ending
    case .known: kept = ending
    }
    return (model.with(chat: Chat(items: before + items, ending: kept)), [])
  case .usage(let usage):
    return (model.with(usage: usage), [])
  case .vitals(let vitals):
    return (model.with(vitals: vitals), [])
  case .screen(let pane, let size, let bytes):
    return (model, model.current == .pane(pane) ? [.draw(.fresh(size, bytes))] : [])
  case .output(let pane, let bytes):
    return (model, model.current == .pane(pane) ? [.draw(.more(bytes))] : [])
  case .sized(let pane, let size):
    return (model, model.current == .pane(pane) ? [.draw(.sized(size))] : [])
  case .opened(let pane):
    if model.current == .pane(pane) { return (model.with(place: .pane), []) }
    return (model.with(current: .pane(pane), chat: .empty, place: .pane), [.watch(pane)])
  case .backed:
    switch model.place {
    case .pane:
      // 戻ると、今いる Space のタブの一覧
      return (model.with(place: model.slot.map { Place.tabs($0.space) } ?? .spaces), [])
    case .tabs, .spaces:
      return (model.with(place: .spaces), [])
    }
  case .pickedSpace(let space):
    return (model.with(place: .tabs(space)), [])
  }
}
