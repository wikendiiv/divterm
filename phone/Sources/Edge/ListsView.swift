import SwiftUI

/// 一覧の上の行。
private struct ListHeader<Lead: View>: View {
  let title: String
  let note: String
  @ViewBuilder let lead: Lead

  var body: some View {
    HStack(spacing: 8) {
      lead
      Text(title).font(.system(size: 17, weight: .bold)).lineLimit(1)
      Text(note).foregroundStyle(Ink.mid)
      Spacer()
    }
    .padding(.horizontal, 12).frame(height: 56).background(Ink.board, ignoresSafeAreaEdges: .top)
    .overlay(alignment: .bottom) { Ink.face.frame(height: 1) }
  }
}

/// 一覧の下の、大きいボタン。
private struct AddButton: View {
  let text: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Text(text).font(.bold14).foregroundStyle(Ink.text)
        .frame(maxWidth: .infinity, minHeight: 48)
        .background(Ink.face, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Ink.edge, lineWidth: 1))
    }
    .buttonStyle(.plain)
  }
}

/// Space の一覧。一番上に、答えを待っているペイン。
struct SpacesView: View {
  let store: Store

  var body: some View {
    let model = store.model
    VStack(spacing: 0) {
      ListHeader(title: "Space", note: "Mac") {}
      LinkBanner(link: model.link)
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          if model.slots.isEmpty { empty(model) }
          if !model.attention.isEmpty {
            Text("要対応 \(model.attention.count)").font(.bold14).foregroundStyle(Ink.peach)
              .padding(.horizontal, 16).padding(.vertical, 6)
            ForEach(model.attention) { pane in
              row(
                mark: pane.status.mark, color: pane.status.color, name: pane.status.word,
                note: "\(pane.space.text) › \(pane.tab.text)", isHere: false
              ) { store.handle(.opened(pane.id)) }
            }
            Ink.face.frame(height: 1).padding(.horizontal, 16).padding(.vertical, 8)
          }
          ForEach(model.spaces, id: \.self) { space in
            let inside = model.slots.filter { $0.space == space }
            let urgent = inside.first { $0.front.status.needsAnswer == .yes }?.front.status
            row(
              mark: urgent?.mark ?? "", color: urgent?.color ?? Ink.mid, name: space.text,
              note: "\(model.tabs(in: space).count) タブ ›", isHere: model.slot?.space == space
            ) { store.handle(.pickedSpace(space)) }
          }
        }
        .padding(.vertical, 8)
      }
      .opacity(model.link == .online ? 1 : 0.5)
      VStack(spacing: 8) {
        if model.grant != .read, !model.slots.isEmpty {
          AddButton(text: "＋ Space") {
            store.open(isSpace: true, near: (model.slot ?? model.slots.first)?.term?.id)
          }
        }
        Button("この Mac とのつながりをやめる") { store.unpair() }
          .buttonStyle(.plain).font(.small12).foregroundStyle(Ink.dim).frame(minHeight: 32)
      }
      .padding(.horizontal, 16).padding(.vertical, 8).background(Ink.board)
      .overlay(alignment: .top) { Ink.face.frame(height: 1) }
    }
  }

  private func row(
    mark: String, color: Color, name: String, note: String, isHere: Bool,
    _ act: @escaping () -> Void
  ) -> some View {
    Button(action: act) {
      HStack(spacing: 10) {
        Text(name).font(.bold14).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
        Text(mark).font(.bold14).foregroundStyle(color)
        Text(note).foregroundStyle(Ink.mid).lineLimit(1)
      }
      .padding(.horizontal, 16).frame(minHeight: 56)
      .background(isHere ? Ink.face : .clear).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  @ViewBuilder private func empty(_ model: Model) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      if model.link == .online {
        Text("動いている claude も端末もありません").font(.bold14)
        Text("Mac のアプリで端末を開くか、Mac のターミナルで、次のように始めます。").foregroundStyle(Ink.mid)
        Text("$ divterm-next claude\n$ divterm-next shell")
          .padding(.horizontal, 8).padding(.vertical, 6)
          .background(Ink.floor, in: RoundedRectangle(cornerRadius: 4))
      } else {
        Text("Mac とつながっていません").font(.bold14)
        Text("Mac と iPhone の Tailscale が入か、確かめます。").foregroundStyle(Ink.mid)
        Text("Tailscale の決まり（ACL）で、iPhone から Mac の 47160 番が通ることも要ります。")
          .foregroundStyle(Ink.mid)
      }
    }
    .padding(16)
  }
}

/// 1 つの Space のタブ。タブの行の中に、ペインの札が並ぶ。
struct TabsView: View {
  let store: Store
  let space: Label

  var body: some View {
    let model = store.model
    let here = model.slot
    VStack(spacing: 0) {
      ListHeader(title: space.text, note: "タブ") {
        Button {
          store.handle(.backed)
        } label: {
          RoundFace(text: "‹")
        }
        .buttonStyle(.plain).accessibilityLabel("Space の一覧へ戻る")
      }
      LinkBanner(link: model.link)
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(model.tabs(in: space), id: \.self) { tab in
            let slots = model.slots(in: space, tab: tab)
            let isHere = here?.space == space && here?.tab == tab
            VStack(alignment: .leading, spacing: 4) {
              Button {
                if let first = slots.first { store.handle(.opened(first.front.id)) }
              } label: {
                HStack(spacing: 10) {
                  Text(tab.text).font(.bold14).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                  Text("\(slots.count) ペイン ›").foregroundStyle(Ink.mid)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                  ForEach(slots) { slot in chip(slot, isHere: here?.id == slot.id) }
                }
              }
            }
            .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 12)
            .background(isHere ? Ink.board : .clear)
            .overlay(alignment: .bottom) { Ink.face.frame(height: 1) }
          }
        }
      }
      .opacity(model.link == .online ? 1 : 0.5)
      if model.grant != .read {
        AddButton(text: "＋ タブ") {
          store.open(isSpace: false, near: model.slots.first { $0.space == space }?.term?.id)
        }
        .padding(.horizontal, 16).padding(.vertical, 8).background(Ink.board)
        .overlay(alignment: .top) { Ink.face.frame(height: 1) }
      }
    }
  }

  private func chip(_ slot: Slot, isHere: Bool) -> some View {
    let front = slot.front
    return Button {
      store.handle(.opened(front.id))
    } label: {
      HStack(spacing: 6) {
        Text(slot.agent == nil ? "$" : front.status.mark.isEmpty ? "✳" : front.status.mark)
          .font(.bold14).foregroundStyle(slot.agent == nil ? Ink.mid : front.status.color)
        Text(slot.agent == nil ? slot.anchor.label.text : "claude").lineLimit(1)
      }
      .padding(.horizontal, 12).frame(minHeight: 44)
      .background(Ink.board, in: RoundedRectangle(cornerRadius: 8))
      .overlay(RoundedRectangle(cornerRadius: 8).stroke(isHere ? Ink.blue : Ink.edge, lineWidth: 1))
    }
    .buttonStyle(.plain)
  }
}
