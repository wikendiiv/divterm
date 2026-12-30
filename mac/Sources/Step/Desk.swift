/// 机の上の並び：Space › タブ › 分割の木 › ペイン。画面は、これだけを見て描く。
/// 木の決まりは `Proofs/Desk.lean` で証明する。

enum Axis: Hashable, Sendable, Codable {
  /// 左と右。
  case side
  /// 上と下。
  case stack
}

/// 葉はペイン。枝は、2 つに分けた所。
indirect enum Tree: Hashable, Sendable, Codable {
  case leaf(PaneName)
  case split(Axis, Tree, Tree)
}

extension Tree {
  var leaves: [PaneName] {
    switch self {
    case .leaf(let name): [name]
    case .split(_, let first, let second): first.leaves + second.leaves
    }
  }

  /// `target` のペインを 2 つに分け、後ろに `new` を置く。証明：Desk.split_keeps、Desk.split_adds
  func splitting(_ axis: Axis, at target: PaneName, new: PaneName) -> Tree {
    switch self {
    case .leaf(let name):
      name == target ? .split(axis, .leaf(name), .leaf(new)) : self
    case .split(let other, let first, let second):
      .split(
        other, first.splitting(axis, at: target, new: new),
        second.splitting(axis, at: target, new: new))
    }
  }

  /// ペインを取り除く。最後の 1 枚なら、木ごとなくなる。証明：Desk.remove_exact
  func removing(_ target: PaneName) -> Tree? {
    switch self {
    case .leaf(let name):
      return name == target ? nil : self
    case .split(let axis, let first, let second):
      switch (first.removing(target), second.removing(target)) {
      case (.some(let one), .some(let other)): return .split(axis, one, other)
      case (.some(let one), .none): return one
      case (.none, .some(let other)): return other
      case (.none, .none): return nil
      }
    }
  }
}

struct Tab: Hashable, Sendable, Codable, Identifiable {
  let id: TabID
  let tree: Tree
  /// 打つ先。いつも、木の中にある。
  let focus: PaneName
}

enum Front: Hashable, Sendable, Codable {
  case none
  case tab(TabID)
}

struct Space: Hashable, Sendable, Codable, Identifiable {
  let id: SpaceID
  let name: Label
  let tabs: [Tab]
  let front: Front
}

struct Desk: Hashable, Sendable, Codable {
  let spaces: [Space]
  let front: SpaceID
  let next: Serial

  static let start = Desk(
    spaces: [Space(id: SpaceID(number: 1), name: Label(text: "1"), tabs: [], front: .none)],
    front: SpaceID(number: 1), next: Serial(number: 2))
}

enum Way: Sendable {
  case next, previous
}

enum DeskEvent: Sendable {
  case newTab(PaneName)
  case split(Axis, PaneName)
  /// 打つ先のペインを閉じる。
  case close
  /// 中のプログラムが終わった。
  case ended(PaneName)
  case focused(PaneName)
  case pickedTab(TabID)
  case pickedSpace(SpaceID)
  case newSpace
  case stepPane(Way)
  case stepTab(Way)
  case stepSpace(Way)
  case tabAt(Ordinal)
  case spaceAt(Ordinal)
}

enum DeskEffect: Hashable, Sendable {
  case spawn(PaneName)
  case close(PaneName)
  case focus(PaneName)
}

extension Space {
  var tab: Tab? {
    switch front {
    case .none: nil
    case .tab(let id): tabs.first { $0.id == id }
    }
  }

  var panes: [PaneName] { tabs.flatMap(\.tree.leaves) }

  fileprivate func with(tabs: [Tab], front: Front) -> Space {
    Space(id: id, name: name, tabs: tabs, front: front)
  }

  fileprivate func replacing(_ tab: Tab) -> Space {
    with(tabs: tabs.map { $0.id == tab.id ? tab : $0 }, front: front)
  }

  /// ペインを取り除く。空になったタブは消し、前に出すタブを選び直す。
  fileprivate func removing(_ name: PaneName) -> Space {
    let kept = tabs.compactMap { tab -> Tab? in
      guard let tree = tab.tree.removing(name) else { return nil }
      let leaves = tree.leaves
      let focus = leaves.contains(tab.focus) ? tab.focus : (leaves.last ?? tab.focus)
      return Tab(id: tab.id, tree: tree, focus: focus)
    }
    let still = kept.contains { Front.tab($0.id) == front }
    let fallen = kept.last.map { Front.tab($0.id) } ?? Front.none
    return with(tabs: kept, front: still ? front : fallen)
  }
}

extension Desk {
  var space: Space? { spaces.first { $0.id == front } }

  var tab: Tab? { space?.tab }

  var panes: [PaneName] { spaces.flatMap(\.panes) }

  fileprivate func with(spaces: [Space]? = nil, front: SpaceID? = nil, next: Serial? = nil) -> Desk
  {
    Desk(spaces: spaces ?? self.spaces, front: front ?? self.front, next: next ?? self.next)
  }

  fileprivate func replacing(_ space: Space) -> Desk {
    with(spaces: spaces.map { $0.id == space.id ? space : $0 })
  }

  fileprivate var focusing: [DeskEffect] {
    tab.map { [.focus($0.focus)] } ?? []
  }
}

private func stepped<Item: Equatable>(_ items: [Item], from item: Item, _ way: Way) -> Item {
  guard let at = items.firstIndex(of: item) else { return item }
  switch way {
  case .next: return items[(at + 1) % items.count]
  case .previous: return items[(at + items.count - 1) % items.count]
  }
}

/// 並びを受けて、次の並びと、頼むことを返す。
func reduce(_ desk: Desk, _ event: DeskEvent) -> (Desk, [DeskEffect]) {
  guard let space = desk.space else { return (desk, []) }
  switch event {
  case .newTab(let name):
    let tab = Tab(id: TabID(number: desk.next.number), tree: .leaf(name), focus: name)
    let grown = space.with(tabs: space.tabs + [tab], front: .tab(tab.id))
    return (desk.replacing(grown).with(next: desk.next.after), [.spawn(name), .focus(name)])
  case .split(let axis, let name):
    // 分ける先がなければ、新しいタブにする
    guard let tab = space.tab else { return reduce(desk, .newTab(name)) }
    let tree = tab.tree.splitting(axis, at: tab.focus, new: name)
    let grown = space.replacing(Tab(id: tab.id, tree: tree, focus: name))
    return (desk.replacing(grown), [.spawn(name), .focus(name)])
  case .close:
    return (desk, space.tab.map { [.close($0.focus)] } ?? [])
  case .ended(let name):
    let next = desk.with(spaces: desk.spaces.map { $0.removing(name) })
    return (next, next.focusing)
  case .focused(let name):
    guard let tab = space.tab, tab.tree.leaves.contains(name), tab.focus != name else {
      return (desk, [])
    }
    return (desk.replacing(space.replacing(Tab(id: tab.id, tree: tab.tree, focus: name))), [])
  case .pickedTab(let id):
    guard space.tabs.contains(where: { $0.id == id }) else { return (desk, []) }
    let next = desk.replacing(space.with(tabs: space.tabs, front: .tab(id)))
    return (next, next.focusing)
  case .pickedSpace(let id):
    guard desk.spaces.contains(where: { $0.id == id }) else { return (desk, []) }
    let next = desk.with(front: id)
    return (next, next.focusing)
  case .newSpace:
    let id = SpaceID(number: desk.next.number)
    let made = Space(id: id, name: Label(text: "\(desk.spaces.count + 1)"), tabs: [], front: .none)
    return (desk.with(spaces: desk.spaces + [made], front: id, next: desk.next.after), [])
  case .stepPane(let way):
    guard let tab = space.tab else { return (desk, []) }
    let focus = stepped(tab.tree.leaves, from: tab.focus, way)
    let next = desk.replacing(space.replacing(Tab(id: tab.id, tree: tab.tree, focus: focus)))
    return (next, [.focus(focus)])
  case .stepTab(let way):
    guard let tab = space.tab else { return (desk, []) }
    return reduce(desk, .pickedTab(stepped(space.tabs.map(\.id), from: tab.id, way)))
  case .stepSpace(let way):
    return reduce(desk, .pickedSpace(stepped(desk.spaces.map(\.id), from: space.id, way)))
  case .tabAt(let at):
    guard space.tabs.indices.contains(at.number - 1) else { return (desk, []) }
    return reduce(desk, .pickedTab(space.tabs[at.number - 1].id))
  case .spaceAt(let at):
    guard desk.spaces.indices.contains(at.number - 1) else { return (desk, []) }
    return reduce(desk, .pickedSpace(desk.spaces[at.number - 1].id))
  }
}
