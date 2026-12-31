import SwiftTerm
import SwiftUI

private struct TermHost: NSViewRepresentable {
  let session: Session
  let isShown: Bool

  func makeNSView(context: Context) -> ComposingTerminalView { session.view }

  /// 前に出ていないタブの画面は、外さずに隠す。外すと、付け直す時に一瞬だけ小さくなり、行が切り詰められる。
  func updateNSView(_ view: ComposingTerminalView, context: Context) { view.isHidden = !isShown }
}

/// 分割の木を、そのまま並べる。
struct TreeView: View {
  let store: Store
  let tree: Tree
  let focus: PaneName
  let isShown: Bool

  var body: some View {
    switch tree {
    case .leaf(let name):
      Group {
        if let session = store.sessions[name] {
          TermHost(session: session, isShown: isShown).id(name)
        } else {
          Text("始めています…").foregroundStyle(Ink.dim)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }
      .padding(2)
      .overlay(alignment: .top) { (name == focus ? Ink.blue : Ink.face).frame(height: 1) }
    case .split(.side, let share, let first, let second):
      GeometryReader { room in
        HStack(spacing: 0) {
          TreeView(store: store, tree: first, focus: focus, isShown: isShown)
            .frame(width: max((room.size.width - 1) * CGFloat(share.percent) / 100, 1))
          Ink.face.frame(width: 1)
          TreeView(store: store, tree: second, focus: focus, isShown: isShown)
        }
      }
    case .split(.stack, let share, let first, let second):
      GeometryReader { room in
        VStack(spacing: 0) {
          TreeView(store: store, tree: first, focus: focus, isShown: isShown)
            .frame(height: max((room.size.height - 1) * CGFloat(share.percent) / 100, 1))
          Ink.face.frame(height: 1)
          TreeView(store: store, tree: second, focus: focus, isShown: isShown)
        }
      }
    }
  }
}

struct SidebarView: View {
  let store: Store

  var body: some View {
    let desk = store.desk
    VStack(alignment: .leading, spacing: 0) {
      ScrollView {
        VStack(alignment: .leading, spacing: 2) {
          ForEach(desk.spaces) { space in
            let isFront = space.id == desk.front
            Button {
              store.handle(.pickedSpace(space.id))
            } label: {
              HStack(spacing: 6) {
                spaceMark(space)
                Text(space.title.text).font(.bold13)
                  .foregroundStyle(isFront ? Ink.blue : Ink.mid)
                // 道具が付けた印（`gh` など）
                let marks = (store.marks.spaces[space.id] ?? [:]).sorted {
                  $0.key.text < $1.key.text
                }
                Text(marks.map(\.value.text).joined(separator: " ")).font(.small11)
                  .foregroundStyle(Ink.peach).lineLimit(1)
                Spacer()
              }
            }
            .buttonStyle(.plain).padding(.horizontal, 8).padding(.top, 8)
            if store.renaming == space.id {
              RenameField(store: store, space: space)
            } else if let git = store.gits[space.id] {
              Text(git.text).font(.small11).foregroundStyle(Ink.dim).lineLimit(1)
                .padding(.horizontal, 14)
            }
            ForEach(space.tabs) { tab in
              ForEach(tab.tree.leaves, id: \.self) { name in
                row(space: space, tab: tab, name: name, isFront: isFront)
              }
            }
          }
        }
      }
      Button("＋ Space") { store.openSpace() }
        .buttonStyle(.plain).foregroundStyle(Ink.dim).padding(8)
    }
    // 上は、窓の 3 つのボタンの分を空ける。色は塗らない。窓の背景が、そのまま見える
    .padding(.top, Bar.height).frame(width: store.sidebarWidth)
    .overlay(alignment: .trailing) { Ink.face.frame(width: 1) }
    .overlay(alignment: .trailing) { SidebarEdge(store: store) }
  }

  /// `claude` の様子の印。`claude` が動いていないペインには、付けない。
  @ViewBuilder private func mark(_ work: Work?) -> some View {
    switch work {
    case .working: Text("●").foregroundStyle(Ink.blue)
    case .waiting: Text("!").fontWeight(.bold).foregroundStyle(Ink.peach)
    case .done: Text("✓").foregroundStyle(Ink.green)
    case .stopped: Text("■").foregroundStyle(Ink.dim)
    case .failed: Text("×").foregroundStyle(Ink.red)
    case .idle: Text("○").foregroundStyle(Ink.dim)
    case .none: EmptyView()
    }
  }

  /// Space の中で、一番急ぐ状態。
  @ViewBuilder private func spaceMark(_ space: Space) -> some View {
    let works = space.panes.compactMap { store.board.works[$0] }
    let urgent = works.first { $0 == .waiting } ?? works.first { $0 == .working } ?? works.first
    mark(urgent)
  }

  private func row(space: Space, tab: Tab, name: PaneName, isFront: Bool) -> some View {
    let session = store.sessions[name]
    let isHere = isFront && space.front == .tab(tab.id) && tab.focus == name
    return Button {
      store.handle(.pickedSpace(space.id))
      store.handle(.pickedTab(tab.id))
      store.handle(.focused(name))
      store.handle(.stepPane(.next))
      store.handle(.stepPane(.previous))
    } label: {
      HStack(spacing: 6) {
        mark(store.board.works[name])
        Text(session?.folder.text ?? "…").foregroundStyle(isHere ? Ink.text : Ink.mid)
        Text(session?.program.text ?? "").foregroundStyle(Ink.dim)
        Spacer()
      }
      .font(.small11).lineLimit(1).padding(.horizontal, 14).padding(.vertical, 3)
      .overlay(alignment: .leading) { (isHere ? Ink.blue : SwiftUI.Color.clear).frame(width: 2) }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }
}

/// 一番上の行。窓の 3 つのボタンと、同じ高さ。
enum Bar {
  static let height: CGFloat = 28
  static let lights: CGFloat = 76
}

struct TabBarView: View {
  let store: Store
  let space: Space

  var body: some View {
    HStack(spacing: 1) {
      // 横の一覧をしまった時は、窓の 3 つのボタンの分を空ける
      if !store.showsSidebar { SwiftUI.Color.clear.frame(width: Bar.lights) }
      let counted = store.manners.counted(space.tabs).map(\.id)
      ForEach(space.tabs) { tab in
        let isFront = space.front == .tab(tab.id)
        let number = counted.firstIndex(of: tab.id).map { "\($0 + 1) " } ?? ""
        Button {
          store.handle(.pickedTab(tab.id))
        } label: {
          Text("\(number)\(store.title(of: tab).text)")
            .font(.small11).lineLimit(1).foregroundStyle(isFront ? Ink.text : Ink.dim)
            .padding(.horizontal, 12).frame(height: Bar.height)
            .overlay(alignment: .bottom) {
              (isFront ? Ink.blue : SwiftUI.Color.clear).frame(height: 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }
      Spacer()
      Text(store.status.text).font(.small11).foregroundStyle(Ink.dim).lineLimit(1)
        .padding(.trailing, 10)
    }
    .frame(height: Bar.height)
  }
}

/// Space の名前を打つ欄。Enter で決め、Esc でやめる。空にすると、番号に戻る。
private struct RenameField: View {
  let store: Store
  let space: Space
  @State private var text = ""
  @FocusState private var isTyping: Bool

  var body: some View {
    TextField("Space の名前", text: $text)
      .textFieldStyle(.plain).font(.small11).focused($isTyping)
      .padding(.horizontal, 6).padding(.vertical, 3)
      .background(Ink.face.opacity(0.6), in: RoundedRectangle(cornerRadius: 4))
      .padding(.horizontal, 10)
      .onAppear {
        text = space.name.text.allSatisfy(\.isNumber) ? "" : space.name.text
        isTyping = true
      }
      .onSubmit {
        store.handle(
          .renamedSpace(space.id, Label(text: text.trimmingCharacters(in: .whitespaces))))
        store.renaming = nil
      }
      .onExitCommand { store.renaming = nil }
  }
}

/// 横の一覧の右の境目。引くと、幅が変わる。二度押すと、始めの幅に戻る。
private struct SidebarEdge: View {
  let store: Store
  @State private var from: Double?

  var body: some View {
    Color.clear.frame(width: 7).contentShape(Rectangle())
      .onTapGesture(count: 2) { store.resetSidebar() }
      .onHover { isOver in
        if isOver { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
      }
      .gesture(
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
          .onChanged { drag in
            let start = from ?? store.sidebarWidth
            from = start
            store.resizeSidebar(to: start + drag.translation.width)
          }
          .onEnded { _ in from = nil }
      )
      .accessibilityLabel("横の一覧の幅。引いて変えます")
  }
}

/// 窓を透かし、向こうをぼかす。背景の色は、この上に、濃さを付けて 1 枚だけ塗る。
private struct WindowBack: NSViewRepresentable {
  let blurs: Bool

  func makeNSView(context: Context) -> NSVisualEffectView {
    let view = NSVisualEffectView()
    view.blendingMode = .behindWindow
    view.material = .fullScreenUI
    view.state = .active
    return view
  }

  func updateNSView(_ view: NSVisualEffectView, context: Context) {
    view.isHidden = !blurs
    DispatchQueue.main.async {
      view.window?.isOpaque = false
      view.window?.backgroundColor = .clear
    }
  }
}

struct DeskView: View {
  let store: Store

  var body: some View {
    let desk = store.desk
    HStack(spacing: 0) {
      if store.showsSidebar { SidebarView(store: store) }
      VStack(spacing: 0) {
        if let space = desk.space {
          TabBarView(store: store, space: space)
          if space.tab != nil {
            // 全部の Space の、全部のタブを重ねて置き、前のものだけを見せる
            ZStack {
              ForEach(desk.spaces) { each in
                ForEach(each.tabs) { tab in
                  let isFront = each.id == desk.front && each.front == .tab(tab.id)
                  let shown = store.isZoomed && isFront ? Tree.leaf(tab.focus) : tab.tree
                  TreeView(store: store, tree: shown, focus: tab.focus, isShown: isFront)
                    .opacity(isFront ? 1 : 0).allowsHitTesting(isFront)
                }
              }
            }
          } else {
            VStack(spacing: 6) {
              Text("ペインがありません").font(.bold13)
              Text("⌘T で開きます。⌘D で右に、⇧⌘D で下に分けます。").foregroundStyle(Ink.mid)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
          }
        }
        HStack(spacing: 12) {
          Text(store.board.usage.text)
          Text(store.board.vitals.text).foregroundStyle(Ink.mid)
          Text(store.board.phones.text).foregroundStyle(Ink.mid)
          Text("ペイン \(desk.panes.count)").foregroundStyle(Ink.dim)
          Text(store.trouble).foregroundStyle(Ink.peach)
          Text(store.stale.text).foregroundStyle(Ink.red)
          Text(store.notice.text).foregroundStyle(Ink.green)
          Spacer()
        }
        .font(.small11).padding(.horizontal, 10).frame(height: 22)
        .overlay(alignment: .top) { Ink.face.frame(height: 1) }
      }
    }
    .font(.body13).foregroundStyle(Ink.text)
    .ignoresSafeArea(.container, edges: .top)
    // 背景は、窓の全体に 1 枚だけ。横の一覧・タブの行・端末・下の行は、この上に透明で乗る
    .background {
      ZStack {
        WindowBack(blurs: store.blurs)
        Ink.ground.opacity(store.opacity)
      }
      .ignoresSafeArea()
    }
  }
}
