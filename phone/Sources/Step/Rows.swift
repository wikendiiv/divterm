/// 会話を、画面の行に並べる。

enum Mark: Sendable {
  case done, failed, running
}

struct ToolLine: Hashable, Sendable {
  let mark: Mark
  let name: Label
  let summary: Label
  let diff: [DiffLine]
}

enum RowBody: Hashable, Sendable {
  case mine(Label)
  case text(Label)
  case writing(Label)
  case tool(ToolLine)
  case thinking
  case say(Say)
}

struct Row: Hashable, Sendable, Identifiable {
  let id: Label
  let body: RowBody
}

private func outcomes(_ items: [Item]) -> [Label: Outcome] {
  items.reduce(into: [:]) { found, item in
    switch item {
    case .result(let id, let outcome): found[id] = outcome
    case .mine, .text, .tool: break
    }
  }
}

private func mark(_ outcome: Outcome?) -> Mark {
  switch outcome {
  case .none: .running
  case .some(.fine): .done
  case .some(.failed): .failed
  }
}

func rows(_ chat: Chat) -> [Row] {
  let results = outcomes(chat.items)
  let past: [RowBody] = chat.items.compactMap { item in
    switch item {
    case .mine(let text): .mine(text)
    case .text(let text): .text(text)
    case .tool(let id, let name, let summary, let diff):
      .tool(ToolLine(mark: mark(results[id]), name: name, summary: summary, diff: diff))
    case .result: nil
    }
  }
  let live: [RowBody]
  switch chat.ending {
  case .unknown: live = []
  case .known(let tail):
    live = tail.live.map { part in
      switch part {
      case .text(let text): .writing(text)
      case .tool(_, let name):
        .tool(ToolLine(mark: .running, name: name, summary: .empty, diff: []))
      case .thinking: .thinking
      case .say(let say): .say(say)
      }
    }
  }
  return (past + live).enumerated().map { Row(id: Label(text: "\($0.offset)"), body: $0.element) }
}
