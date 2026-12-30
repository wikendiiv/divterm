import SwiftUI

/// 切替。左に Space の帯、右にタブとペイン（B 案）。
struct DrawerView: View {
  let store: Store
  let pick: RailPick

  var body: some View {
    let model = store.model
    VStack(spacing: 0) {
      HStack(spacing: 0) {
        rail(model)
        list(model)
      }
      if model.grant != .read {
        HStack(spacing: 8) {
          addButton("＋ タブ") { store.open(isSpace: false) }
          addButton("＋ Space") { store.open(isSpace: true) }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .overlay(alignment: .top) { Ink.face.frame(height: 1) }
      }
      Button("この Mac とのつながりをやめる") { store.unpair() }
        .buttonStyle(.plain).foregroundStyle(Ink.dim).lineLimit(1)
        .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading).padding(.horizontal, 12)
        .overlay(alignment: .top) { Ink.face.frame(height: 1) }
    }
    .frame(width: 316).background(Ink.board)
    .overlay(alignment: .trailing) { Ink.edge.frame(width: 1) }
    .shadow(color: .black.opacity(0.4), radius: 10, x: 6)
  }

  private func addButton(_ text: String, _ act: @escaping () -> Void) -> some View {
    Button(action: act) {
      Text(text).font(.bold14).foregroundStyle(Ink.blue)
        .frame(maxWidth: .infinity, minHeight: 40)
        .background(Ink.face, in: RoundedRectangle(cornerRadius: 6))
    }
    .buttonStyle(.plain)
  }

  private func rail(_ model: Model) -> some View {
    ScrollView {
      VStack(spacing: 8) {
        railButton(
          "!\(model.attention.count)", to: .attention, color: Ink.peach, isHere: false, badge: nil)
        ForEach(model.spaces, id: \.self) { space in
          let inside = model.panes.filter { $0.space == space }
          let urgent =
            inside.first { $0.status == .approval || $0.status == .plan }
            ?? inside.first { $0.status == .question }
          railButton(
            String(space.text.prefix(3)), to: .space(space), color: Ink.text,
            isHere: model.pane?.space == space, badge: urgent?.status)
        }
      }
      .padding(.vertical, 8).frame(width: 60)
    }
    .frame(width: 60).background(Ink.floor)
    .overlay(alignment: .trailing) { Ink.face.frame(width: 1) }
  }

  private func railButton(
    _ text: String, to target: RailPick, color: Color, isHere: Bool, badge: Status?
  ) -> some View {
    let isPicked = pick == target
    return Button {
      store.handle(.pickedRail(target))
    } label: {
      Text(text).font(.bold14).foregroundStyle(isPicked ? Ink.ground : color)
        .frame(width: 44, height: 44)
        .background(isPicked ? Ink.blue : Ink.face, in: RoundedRectangle(cornerRadius: 8))
        .overlay(
          RoundedRectangle(cornerRadius: 8)
            .stroke(isPicked || isHere ? Ink.blue : Ink.edge, lineWidth: 1)
        )
        .overlay(alignment: .topTrailing) {
          if let badge {
            Text(badge.mark).font(.bold14).foregroundStyle(Ink.floor)
              .frame(width: 18, height: 20)
              .background(badge.color, in: RoundedRectangle(cornerRadius: 4))
              .offset(x: 6, y: -6)
          }
        }
    }
    .buttonStyle(.plain)
  }

  private func list(_ model: Model) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        switch pick {
        case .attention:
          title("要対応", "\(model.attention.count) 件")
          ForEach(model.attention) { pane in
            paneRow(
              model, pane, index: pane.status.mark, name: "\(pane.space.text) › \(pane.tab.text)")
          }
        case .space(let space):
          let inside = model.panes.filter { $0.space == space }
          let tabs = inside.reduce(into: [Label]()) { found, pane in
            if !found.contains(pane.tab) { found.append(pane.tab) }
          }
          title(space.text, "\(tabs.count) タブ")
          ForEach(tabs, id: \.self) { tab in
            let panes = inside.filter { $0.tab == tab }
            HStack(spacing: 8) {
              Text(tab.text).font(.bold14).foregroundStyle(Ink.tabName).lineLimit(1)
              Ink.edge.frame(height: 1)
              Text("\(panes.count) ペイン").foregroundStyle(Ink.dim).fixedSize()
            }
            .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 2)
            ForEach(Array(panes.enumerated()), id: \.element.id) { at, pane in
              paneRow(model, pane, index: "\(at + 1)", name: pane.label.text)
            }
          }
        }
      }
      .padding(.vertical, 8)
    }
    .frame(maxWidth: .infinity)
  }

  private func title(_ name: String, _ meta: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Text(name).font(.bold14)
      Text(meta).foregroundStyle(Ink.dim)
    }
    .padding(.horizontal, 12).padding(.vertical, 2)
  }

  private func paneRow(_ model: Model, _ pane: Pane, index: String, name: String) -> some View {
    let isHere = model.pane?.id == pane.id
    return Button {
      store.handle(.opened(pane.id))
    } label: {
      HStack(spacing: 8) {
        Text(index).foregroundStyle(pick == .attention ? pane.status.color : Ink.mid)
          .frame(width: 14, alignment: .leading)
        Text(name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
        Text(pick == .attention ? pane.status.word : pane.status.phrase)
          .foregroundStyle(pane.status.color).fixedSize()
      }
      .padding(.leading, 9).padding(.trailing, 10).frame(minHeight: 44)
      .background(isHere ? Ink.face : .clear)
      .overlay(alignment: .leading) { (isHere ? Ink.blue : .clear).frame(width: 3) }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }
}
