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
      HeaderView(store: store)
      if model.link != .online {
        Text(model.link == .connecting ? "Mac につないでいます…" : "Mac とつながりません。つなぎ直しています…")
          .font(.small12).foregroundStyle(Ink.peach)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 10).padding(.vertical, 4).background(Ink.floor)
      }
      ZStack(alignment: .leading) {
        content(model).opacity(model.link == .online ? 1 : 0.5)
        if case .open(let pick) = model.drawer {
          Ink.floor.opacity(0.62).onTapGesture { store.handle(.closedDrawer) }
          DrawerView(store: store, pick: pick).transition(.move(edge: .leading))
        }
      }
      .clipped()
      .animation(.easeInOut(duration: 0.22), value: model.drawer)
      if model.drawer == .closed { PageDots(store: store) }
      FooterView(usage: model.usage, vitals: model.vitals)
    }
  }

  @ViewBuilder private func content(_ model: Model) -> some View {
    if let pane = model.pane {
      switch pane.face {
      case .agent:
        VStack(spacing: 0) {
          // 会話は縦にしか動かないので、横に払うと、隣のペインへ移る
          ChatView(store: store, pane: pane).simultaneousGesture(PageDots.swipe(store))
          InputBar(store: store, pane: pane)
        }
      case .term(let size):
        TermView(store: store, size: size)
      }
    } else if model.link != .online {
      VStack(alignment: .leading, spacing: 8) {
        Text("Mac とつながっていません").font(.bold14)
        Text("Mac と iPhone の Tailscale が入か、確かめます。").foregroundStyle(Ink.mid)
        Text("Tailscale の決まり（ACL）で、iPhone から Mac の 47160 番が通ることも要ります。")
          .foregroundStyle(Ink.mid)
      }
      .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    } else {
      VStack(alignment: .leading, spacing: 8) {
        Text("動いている claude も端末もありません").font(.bold14)
        Text("Mac のターミナルで、次のように始めます。").foregroundStyle(Ink.mid)
        Text("$ divterm-next claude\n$ divterm-next shell").padding(.horizontal, 8).padding(
          .vertical, 6
        )
        .background(Ink.floor, in: RoundedRectangle(cornerRadius: 4))
      }
      .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }
}

struct HeaderView: View {
  let store: Store

  var body: some View {
    let model = store.model
    let isOpen = model.drawer != .closed
    let pane = model.pane
    let same = model.siblings
    let at = same.firstIndex { $0.id == pane?.id }
    HStack(spacing: 6) {
      SquareButton(
        text: isOpen ? "×" : "≡", color: isOpen ? Ink.ground : Ink.text,
        fill: isOpen ? Ink.blue : Ink.face, border: isOpen ? Ink.blue : Ink.edge
      ) { store.handle(.toggledDrawer) }
      .accessibilityLabel(isOpen ? "切替画面を閉じる" : "切替画面を開く")
      VStack(alignment: .leading, spacing: 0) {
        Text(isOpen ? "切替" : pane.map { "\($0.space.text) › \($0.tab.text)" } ?? "DivTerm")
          .font(.bold14)
        if let pane {
          let place = "\(pane.space.text) › \(pane.tab.text) › \((at ?? 0) + 1)"
          let state =
            pane.status == .idle
            ? pane.label.text : "\(pane.status.mark) \(pane.label.text) · \(pane.status.word)"
          Text(isOpen ? "いま \(place)" : state)
            .foregroundStyle(isOpen ? Ink.dim : pane.status.color)
        }
      }
      .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
      if !isOpen, let at, !same.isEmpty {
        HStack(spacing: 2) {
          SquareButton(text: "◂", isOff: at == 0) { store.handle(.opened(same[at - 1].id)) }
            .accessibilityLabel("同じタブの前のペイン")
          Text("\(at + 1)/\(same.count)").foregroundStyle(Ink.mid).frame(minWidth: 28)
          SquareButton(text: "▸", isOff: at >= same.count - 1) {
            store.handle(.opened(same[at + 1].id))
          }
          .accessibilityLabel("同じタブの次のペイン")
        }
      }
    }
    .padding(4).frame(height: 52).background(Ink.board, ignoresSafeAreaEdges: .top)
    .overlay(alignment: .bottom) { Ink.face.frame(height: 1) }
  }
}

/// ホーム画面の下の点と同じ。隣にペインがあることと、今どこにいるかを見せる。点を押すか、この帯を横に払うと移る。
struct PageDots: View {
  let store: Store

  /// 横に払ったら、隣のペインへ。縦の動きが大きい時は、何もしない。
  static func swipe(_ store: Store) -> some Gesture {
    DragGesture(minimumDistance: 24).onEnded { drag in
      let across = drag.translation.width
      guard abs(across) > 48, abs(across) > abs(drag.translation.height) * 2 else { return }
      if let next = store.model.neighbor(across < 0 ? .ahead : .back) {
        store.handle(.opened(next.id))
      }
    }
  }

  var body: some View {
    let model = store.model
    let same = model.siblings
    if same.count > 1 {
      HStack(spacing: 0) {
        Text(model.neighbor(.back) == nil ? " " : "‹").frame(width: 28)
        Spacer(minLength: 0)
        HStack(spacing: 9) {
          ForEach(same) { pane in
            let isHere = pane.id == model.pane?.id
            Circle()
              .fill(isHere ? Ink.text : pane.status.needsAnswer == .yes ? Ink.peach : Ink.edge)
              .frame(width: isHere ? 8 : 6, height: isHere ? 8 : 6)
              .frame(width: 14, height: 26).contentShape(Rectangle())
              .onTapGesture { store.handle(.opened(pane.id)) }
          }
        }
        Spacer(minLength: 0)
        Text(model.neighbor(.ahead) == nil ? " " : "›").frame(width: 28)
      }
      .font(.bold14).foregroundStyle(Ink.mid)
      .frame(height: 26).frame(maxWidth: .infinity).background(Ink.board)
      .contentShape(Rectangle()).gesture(Self.swipe(store))
      .accessibilityLabel(
        "ペイン \((same.firstIndex { $0.id == model.pane?.id } ?? 0) + 1)／\(same.count)。横に払うと移ります")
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
