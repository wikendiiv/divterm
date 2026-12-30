import SwiftUI

struct ChatView: View {
  let store: Store
  let pane: Pane

  var body: some View {
    let model = store.model
    GeometryReader { space in
      ScrollView {
        VStack(alignment: .leading, spacing: 8) {
          ForEach(rows(model.chat)) { row in
            RowView(store: store, pane: pane, row: row.body)
          }
          ForEach(pane.asks) { ask in
            AskCard(store: store, pane: pane, ask: ask).id(ask.id)
          }
        }
        .padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 12)
        // 短い会話は上から並べ、長い会話は終わりを見せる
        .frame(maxWidth: .infinity, minHeight: space.size.height, alignment: .topLeading)
      }
      .defaultScrollAnchor(.bottom)
      .scrollDismissesKeyboard(.interactively)
    }
  }
}

struct RowView: View {
  let store: Store
  let pane: Pane
  let row: RowBody

  var body: some View {
    switch row {
    case .mine(let text):
      mine(text.text)
    case .text(let text):
      Text(text.text).textSelection(.enabled)
    case .writing(let text):
      Text(text.text) + Text("▍").foregroundStyle(Ink.blue)
    case .tool(let line):
      tool(line)
    case .thinking:
      HStack(spacing: 8) {
        Spinner()
        Text("考え中…").foregroundStyle(Ink.dim)
      }
    case .say(let say):
      VStack(alignment: .leading, spacing: 2) {
        mine(say.text.text)
        sayNote(say)
      }
    }
  }

  private func mine(_ text: String) -> some View {
    (Text("› ").foregroundStyle(Ink.mid) + Text(text))
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 8).padding(.vertical, 4)
      .background(Ink.face, in: RoundedRectangle(cornerRadius: 4))
  }

  @ViewBuilder private func sayNote(_ say: Say) -> some View {
    switch say.state {
    case .waiting:
      HStack(spacing: 12) {
        Text("送信待ち · 作業の区切りで渡します")
        Button("取り消す") { store.send(Wire.forget(pane.id, id: say.id)) }
          .foregroundStyle(Ink.blue)
      }
      .font(.small12).foregroundStyle(Ink.dim).buttonStyle(.plain)
    case .handed:
      Text("送信しました").font(.small12).foregroundStyle(Ink.dim)
    case .dropped:
      HStack(spacing: 12) {
        Text("渡せませんでした").foregroundStyle(Ink.red)
        if case .known(let tail) = store.model.chat.ending {
          Button("もう一度送る") { store.send(Wire.retry(pane.id, talk: tail.talk, id: say.id)) }
        }
        Button("片付ける") { store.send(Wire.forget(pane.id, id: say.id)) }
      }
      .font(.small12).foregroundStyle(Ink.blue).buttonStyle(.plain)
    }
  }

  private func tool(_ line: ToolLine) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 8) {
        switch line.mark {
        case .done: Text("✓").foregroundStyle(Ink.green)
        case .failed: Text("✕").foregroundStyle(Ink.red)
        case .running: Spinner()
        }
        Text(line.name.text).foregroundStyle(Ink.blue).fixedSize()
        Text(line.summary.text).lineLimit(1).truncationMode(.tail)
        Spacer(minLength: 0)
        if line.mark == .failed { Text("失敗").foregroundStyle(Ink.red).fixedSize() }
      }
      if !line.diff.isEmpty {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(Array(line.diff.enumerated()), id: \.offset) { _, change in
            switch change {
            case .removed(let text): diffLine("- \(text.text)", Ink.red)
            case .added(let text): diffLine("+ \(text.text)", Ink.green)
            }
          }
        }
        .font(.small12).padding(.vertical, 4)
        .background(Ink.board, in: RoundedRectangle(cornerRadius: 4))
      }
    }
  }

  private func diffLine(_ text: String, _ color: Color) -> some View {
    Text(text).foregroundStyle(color).lineLimit(1).truncationMode(.tail)
      .frame(maxWidth: .infinity, minHeight: 18, alignment: .leading)
      .padding(.horizontal, 8).background(color.opacity(0.13))
  }
}

struct InputBar: View {
  let store: Store
  let pane: Pane
  /// ペインごとに持つ。打ちかけの文が、別のペインに送られない。
  @State private var drafts: [PaneID: String] = [:]

  var body: some View {
    let model = store.model
    let draft = Binding(get: { drafts[pane.id] ?? "" }, set: { drafts[pane.id] = $0 })
    let text = draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
    let tail: Tail? = if case .known(let tail) = model.chat.ending { tail } else { nil }
    let canType = model.grant != .read && model.link == .online
    HStack(spacing: 6) {
      Text("›").font(.bold14).foregroundStyle(Ink.blue)
      TextField(
        "", text: draft,
        prompt: Text(canType ? "\(pane.label.text) へのメッセージ" : "この iPhone は見るだけです")
          .foregroundStyle(Ink.dim), axis: .vertical
      )
      .lineLimit(1...5).textFieldStyle(.plain).autocorrectionDisabled()
      .padding(.horizontal, 8).padding(.vertical, 11).frame(minHeight: 44)
      .background(Ink.ground, in: RoundedRectangle(cornerRadius: 6))
      .overlay(RoundedRectangle(cornerRadius: 6).stroke(Ink.edge, lineWidth: 1))
      .disabled(!canType)
      let isOff = text.isEmpty || tail == nil || !canType
      Button {
        guard let tail else { return }
        store.send(Wire.say(pane.id, talk: tail.talk, id: .fresh(), text: text))
        drafts[pane.id] = ""
      } label: {
        Text("送信").font(.bold14).foregroundStyle(Ink.ground)
          .padding(.horizontal, 12).frame(height: 44)
          .background(Ink.blue, in: RoundedRectangle(cornerRadius: 6))
      }
      .buttonStyle(.plain).disabled(isOff).opacity(isOff ? 0.4 : 1)
      let running: TurnNumber? = if case .turn(let turn) = tail?.running { turn } else { nil }
      SquareButton(text: "■", color: Ink.red, isOff: running == nil || !canType) {
        guard let tail, let running else { return }
        store.send(Wire.stop(pane.id, talk: tail.talk, turn: running))
      }
      .accessibilityLabel("中断")
    }
    .padding(.horizontal, 8).padding(.vertical, 6).background(Ink.board)
    .overlay(alignment: .top) { Ink.face.frame(height: 1) }
  }
}
