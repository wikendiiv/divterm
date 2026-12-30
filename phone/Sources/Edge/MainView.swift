import SwiftUI

struct RootView: View {
  let store: Store

  var body: some View {
    Group {
      if store.model.link == .unpaired {
        PairView(store: store)
      } else {
        MainView(store: store)
      }
    }
    .font(.body14).foregroundStyle(Ink.text).background(Ink.ground)
  }
}

struct MainView: View {
  let store: Store

  var body: some View {
    let model = store.model
    VStack(spacing: 0) {
      if model.place == .pane, let slot = model.slot, let pane = model.pane {
        PaneHeader(store: store, slot: slot, pane: pane)
        LinkBanner(link: model.link)
        content(pane).opacity(model.link == .online ? 1 : 0.5)
      } else if case .tabs(let space) = model.place, model.spaces.contains(space) {
        TabsView(store: store, space: space)
        FooterView(usage: model.usage, vitals: model.vitals)
      } else {
        SpacesView(store: store)
        FooterView(usage: model.usage, vitals: model.vitals)
      }
    }
  }

  @ViewBuilder private func content(_ pane: Pane) -> some View {
    switch pane.face {
    case .agent:
      VStack(spacing: 0) {
        // 会話は縦にしか動かないので、横に払うと、隣のペインへ移る
        ChatView(store: store, pane: pane).simultaneousGesture(PaneDots.swipe(store))
        // ペインの点は、打つ所の上。打つ所が、鍵盤のすぐ上に来る
        PaneDots(store: store)
        InputBar(store: store, pane: pane)
      }
    case .term(let size):
      TermView(store: store, size: size)
    }
  }
}

/// つながっていない時の 1 行。
struct LinkBanner: View {
  let link: LinkState

  var body: some View {
    if link != .online {
      Text(link == .connecting ? "Mac につないでいます…" : "Mac とつながりません。つなぎ直しています…")
        .font(.small12).foregroundStyle(Ink.peach)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10).padding(.vertical, 4).background(Ink.floor)
    }
  }
}

/// 丸い 44 のボタンの見た目。
struct RoundFace: View {
  let text: String
  var color = Ink.text

  var body: some View {
    Text(text).font(.system(size: 20, weight: .bold)).foregroundStyle(color)
      .frame(width: 44, height: 44).background(Ink.face, in: Circle())
  }
}

/// ペインの上の行。‹ で、タブの一覧へ戻る。
struct PaneHeader: View {
  let store: Store
  let slot: Slot
  let pane: Pane
  @State private var isClosing = false

  var body: some View {
    let isAgent = pane.face == .agent
    let canType = store.model.grant != .read
    HStack(spacing: 6) {
      Button {
        store.handle(.backed)
      } label: {
        RoundFace(text: "‹")
      }
      .buttonStyle(.plain).accessibilityLabel("タブの一覧へ戻る")
      Text(isAgent ? "✳" : "$").font(.bold14).foregroundStyle(Ink.floor)
        .frame(width: 30, height: 30)
        .background(isAgent ? Ink.peach : Ink.mid, in: RoundedRectangle(cornerRadius: 8))
      VStack(alignment: .leading, spacing: 0) {
        Text(isAgent ? "Claude Code" : pane.label.text).font(.system(size: 16, weight: .bold))
        if pane.status == .idle {
          Text("\(slot.space.text) › \(slot.tab.text)").font(.small12).foregroundStyle(Ink.mid)
        } else {
          Text("\(pane.status.phrase) · \(slot.tab.text)").font(.small12)
            .foregroundStyle(pane.status.color)
        }
      }
      .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
      if let term = slot.term, let agent = slot.agent {
        HStack(spacing: 0) {
          face("会話", isOn: isAgent) { store.handle(.opened(agent.id)) }
          face("端末", isOn: !isAgent) { store.handle(.opened(term.id)) }
        }
        .padding(2).background(Ink.face, in: Capsule())
      }
      Menu {
        if !isAgent, canType {
          Button("貼り付け") {
            if let text = UIPasteboard.general.string { store.screen.send(text) }
          }
        }
        if slot.term != nil, canType {
          Button("このペインを閉じる", role: .destructive) { isClosing = true }
        }
        Button("Space の一覧へ") {
          store.handle(.backed)
          store.handle(.backed)
        }
      } label: {
        RoundFace(text: "⋯")
      }
      .accessibilityLabel("このペインの操作")
    }
    .padding(.horizontal, 8).frame(height: 56).background(Ink.board, ignoresSafeAreaEdges: .top)
    .overlay(alignment: .bottom) { Ink.face.frame(height: 1) }
    .confirmationDialog(
      "このペインを閉じますか。中で動いているものも終わります。", isPresented: $isClosing, titleVisibility: .visible
    ) {
      Button("閉じる", role: .destructive) { store.closePane() }
      Button("やめる", role: .cancel) {}
    }
  }

  private func face(_ text: String, isOn: Bool, _ act: @escaping () -> Void) -> some View {
    Button(action: act) {
      Text(text).font(.small12).fontWeight(isOn ? .bold : .regular)
        .foregroundStyle(isOn ? Ink.floor : Ink.mid)
        .padding(.horizontal, 10).frame(height: 32)
        .background(isOn ? Ink.blue : .clear, in: Capsule())
    }
    .buttonStyle(.plain)
  }
}

/// 同じタブのペイン。名前つきの点。押すか、会話を横に払うと移る。
struct PaneDots: View {
  let store: Store

  /// 横に払ったら、隣のペインへ。縦の動きが大きい時は、何もしない。
  static func swipe(_ store: Store) -> some Gesture {
    DragGesture(minimumDistance: 24).onEnded { drag in
      let across = drag.translation.width
      guard abs(across) > 48, abs(across) > abs(drag.translation.height) * 2 else { return }
      if let next = store.model.neighbor(across < 0 ? .ahead : .back) {
        store.handle(.opened(next.front.id))
      }
    }
  }

  var body: some View {
    let model = store.model
    let same = model.siblings
    if same.count > 1 {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 6) {
          ForEach(same) { slot in
            let isHere = slot.id == model.slot?.id
            let isUrgent = slot.front.status.needsAnswer == .yes
            Button {
              store.handle(.opened(slot.front.id))
            } label: {
              HStack(spacing: 6) {
                Circle().fill(isUrgent ? Ink.peach : isHere ? Ink.blue : Ink.edge)
                  .frame(width: 8, height: 8)
                Text(slot.agent == nil ? slot.anchor.label.text : "claude").font(.small12)
                  .foregroundStyle(isHere ? Ink.text : Ink.mid).lineLimit(1)
              }
              .padding(.horizontal, 12).frame(height: 36)
              .background(isHere ? Ink.face : .clear, in: Capsule())
              .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.horizontal, 8).frame(maxWidth: .infinity)
      }
      .frame(maxWidth: .infinity).background(Ink.board)
      .overlay(alignment: .top) { Ink.face.frame(height: 1) }
    }
  }
}

struct FooterView: View {
  let usage: Usage
  let vitals: Vitals

  var body: some View {
    HStack(spacing: 12) {
      if case .known(let five, let week) = usage {
        HStack(spacing: 0) {
          Text("C").fontWeight(.bold).foregroundStyle(Ink.peach)
          Text(" \(five.used.value)%·\(week.used.value)%")
          if case .at(let moment) = five.reset {
            TimelineView(.periodic(from: .now, by: 30)) { time in
              Text(" ↻\(Self.left(moment, now: time.date))").foregroundStyle(Ink.dim)
            }
          }
        }
      } else {
        Text("C").fontWeight(.bold).foregroundStyle(Ink.peach)
        Text("—").foregroundStyle(Ink.dim)
      }
      if case .known(let cpu, let used, let total) = vitals {
        Text("CPU").foregroundStyle(Ink.dim) + Text(" \(cpu.value)%")
        Text("MEM").foregroundStyle(Ink.dim) + Text(" \(used.text)/\(total.count / 10)G")
      }
      Spacer()
    }
    .font(.small12).lineLimit(1).padding(.horizontal, 10)
    .frame(height: 24).background(Ink.floor, ignoresSafeAreaEdges: .bottom)
  }

  /// 戻るまでの「時:分」。
  static func left(_ moment: Moment, now: Date) -> String {
    let seconds = max(0, Double(moment.millis) / 1000 - now.timeIntervalSince1970)
    let minutes = Int(seconds / 60)
    return String(format: "%d:%02d", minutes / 60, minutes % 60)
  }
}
