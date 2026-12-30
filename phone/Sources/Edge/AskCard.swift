import SwiftUI

/// 許可・質問・計画のカード。
struct AskCard: View {
  let store: Store
  let pane: Pane
  let ask: Ask
  @State private var picks: [Int: Set<Int>] = [:]

  var body: some View {
    let grant = store.model.grant
    let canAllow = grant == .allow && ask.allowable == .yes
    VStack(alignment: .leading, spacing: 8) {
      switch ask.body {
      case .permit(let tool, let command):
        Text(tool.text == "Bash" ? "! コマンドの実行を許可しますか" : "! \(tool.text) を許可しますか")
          .font(.bold14).foregroundStyle(Ink.peach)
        Text(tool.text == "Bash" ? "$ \(command.text)" : command.text)
          .lineLimit(12).frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 8).padding(.vertical, 6)
          .background(Ink.floor, in: RoundedRectangle(cornerRadius: 4))
        note(canAllow)
        if canAllow { choice("1", "許可", Ink.peach) { allow([]) } }
        if grant != .read { choice(canAllow ? "2" : "1", "拒否", Ink.peach, action: deny) }
      case .plan(let plan):
        Text("! 計画の確認").font(.bold14).foregroundStyle(Ink.peach)
        ScrollView { Text(plan.text).frame(maxWidth: .infinity, alignment: .leading) }
          .frame(maxHeight: 260).padding(.horizontal, 8).padding(.vertical, 6)
          .background(Ink.floor, in: RoundedRectangle(cornerRadius: 4))
        note(canAllow)
        if canAllow { choice("1", "承認して進める", Ink.peach) { allow([]) } }
        if grant != .read { choice(canAllow ? "2" : "1", "やり直させる", Ink.peach, action: deny) }
      case .question(let questions):
        ForEach(Array(questions.enumerated()), id: \.offset) { at, question in
          self.question(at, question)
        }
        if grant != .read {
          let isOff = questions.indices.contains { (picks[$0] ?? []).isEmpty }
          Button {
            allow(
              questions.enumerated().map { at, question in
                (picks[at] ?? []).sorted().map { question.choices[$0].label.text }
              })
          } label: {
            Text("回答する").font(.bold14).foregroundStyle(Ink.ground)
              .frame(maxWidth: .infinity, minHeight: 44)
              .background(Ink.mauve, in: RoundedRectangle(cornerRadius: 6))
          }
          .buttonStyle(.plain).disabled(isOff).opacity(isOff ? 0.4 : 1)
          choice("✕", "答えずに断る", Ink.mauve, action: deny)
        }
      }
    }
    .padding(10).background(Ink.board, in: RoundedRectangle(cornerRadius: 6))
    .overlay(RoundedRectangle(cornerRadius: 6).stroke(tint, lineWidth: 1))
  }

  private var tint: Color {
    switch ask.body {
    case .permit, .plan: Ink.peach
    case .question: Ink.mauve
    }
  }

  private func allow(_ picks: [[String]]) {
    store.send(Wire.allow(pane.id, ask: ask.id, picks: picks))
  }

  private func deny() {
    store.send(Wire.deny(pane.id, ask: ask.id))
  }

  private func note(_ canAllow: Bool) -> some View {
    let first = canAllow ? "PC からも答えられます。" : "許すのは PC で。この iPhone からは断れます。"
    return Text("場所 \(pane.tab.text)\n\(first)先に届いた答えが有効です")
      .font(.small12).foregroundStyle(Ink.mid)
  }

  private func choice(
    _ mark: String, _ text: String, _ color: Color, action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 10) {
        Text(mark).font(.bold14).foregroundStyle(color)
        Text(text)
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 10).frame(minHeight: 44)
      .background(Ink.ground, in: RoundedRectangle(cornerRadius: 6))
      .overlay(RoundedRectangle(cornerRadius: 6).stroke(Ink.edge, lineWidth: 1))
    }
    .buttonStyle(.plain)
  }

  @ViewBuilder private func question(_ at: Int, _ question: Question) -> some View {
    Text("? 質問 · \(question.header.text)").font(.bold14).foregroundStyle(Ink.mauve)
    Text(question.text.text)
    ForEach(Array(question.choices.enumerated()), id: \.offset) { index, option in
      let isPicked = picks[at]?.contains(index) == true
      Button {
        switch question.many {
        case .one: picks[at] = [index]
        case .many: picks[at] = (picks[at] ?? []).symmetricDifference([index])
        }
      } label: {
        HStack(alignment: .top, spacing: 10) {
          Text(isPicked ? "◉" : "○").foregroundStyle(Ink.mauve)
          VStack(alignment: .leading, spacing: 0) {
            Text(option.label.text)
            if !option.detail.text.isEmpty {
              Text(option.detail.text).font(.small12).foregroundStyle(Ink.mid)
            }
          }
          Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).padding(.vertical, 6).frame(minHeight: 44)
        .background(isPicked ? Ink.face : .clear, in: RoundedRectangle(cornerRadius: 6))
        .overlay(
          RoundedRectangle(cornerRadius: 6).stroke(isPicked ? Ink.mauve : Ink.edge, lineWidth: 1))
      }
      .buttonStyle(.plain)
    }
  }
}
