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
  case split(Axis, Share, Tree, Tree)
}

extension Tree {
  var leaves: [PaneName] {
    switch self {
    case .leaf(let name): [name]
    case .split(_, _, let first, let second): first.leaves + second.leaves
    }
  }

  /// `target` のペインを 2 つに分け、後ろに `new` を置く。証明：Desk.split_keeps、Desk.split_adds
  func splitting(_ axis: Axis, at target: PaneName, new: PaneName) -> Tree {
    switch self {
    case .leaf(let name):
      name == target ? .split(axis, .half, .leaf(name), .leaf(new)) : self
    case .split(let other, let share, let first, let second):
      .split(
        other, share, first.splitting(axis, at: target, new: new),
        second.splitting(axis, at: target, new: new))
    }
  }

  /// ペインを取り除く。最後の 1 枚なら、木ごとなくなる。証明：Desk.remove_exact
  func removing(_ target: PaneName) -> Tree? {
    switch self {
    case .leaf(let name):
      return name == target ? nil : self
    case .split(let axis, let share, let first, let second):
      switch (first.removing(target), second.removing(target)) {
      case (.some(let one), .some(let other)): return .split(axis, share, one, other)
      case (.some(let one), .none): return one
      case (.none, .some(let other)): return other
      case (.none, .none): return nil
      }
    }
  }

  /// ペインごとの場所。証明：Desk.areas_are_leaves
  func areas(in area: Area) -> [(PaneName, Area)] {
    switch self {
    case .leaf(let name):
      return [(name, area)]
    case .split(let axis, let share, let first, let second):
      let (one, other) = axis == .side ? area.cutAcross(share) : area.cutDown(share)
      return first.areas(in: one) + second.areas(in: other)
    }
  }

  /// その向きで辺を接している、最初のペイン。証明：Desk.neighbor_is_leaf
  func neighbor(of target: PaneName, _ toward: Toward) -> PaneName? {
    let all = areas(in: .whole)
    guard let own = all.first(where: { $0.0 == target })?.1 else { return nil }
    return all.first { own.touches($0.1, toward) }?.0
  }

  /// この向きに分けた所の中に、`target` がある。
  func covers(_ axis: Axis, _ target: PaneName) -> Bool {
    switch self {
    case .leaf:
      false
    case .split(let other, _, let first, let second):
      (other == axis && leaves.contains(target)) || first.covers(axis, target)
        || second.covers(axis, target)
    }
  }

  /// `target` をいちばん近くで囲む境目を、その向きへ動かす。ペインは増えも減りもしない。
  /// 証明：Desk.resize_keeps
  func resizing(_ target: PaneName, _ toward: Toward) -> Tree {
    switch self {
    case .leaf:
      return self
    case .split(let other, let share, let first, let second):
      let axis = toward.axis
      let isNearest =
        other == axis && leaves.contains(target) && !first.covers(axis, target)
        && !second.covers(axis, target)
      guard isNearest else {
        return .split(other, share, first.resizing(target, toward), second.resizing(target, toward))
      }
      return .split(other, toward.moving(share), first, second)
    }
  }
}

extension Toward {
  var axis: Axis {
    switch self {
    case .left, .right: .side
    case .up, .down: .stack
    }
  }

  /// 境目を、その向きへ動かした取り分。
  func moving(_ share: Share) -> Share {
    switch self {
    case .right, .down: share.wider
    case .left, .up: share.narrower
    }
  }
}

struct Tab: Hashable, Sendable, Codable, Identifiable {
  let id: TabID
  let tree: Tree
  /// 打つ先。いつも、木の中にある。
  let focus: PaneName
  /// 付けた名前。なければ、フォルダの名前を出す。
  let label: Label?

  init(id: TabID, tree: Tree, focus: PaneName, label: Label? = nil) {
    self.id = id
    self.tree = tree
    self.focus = focus
    self.label = label
  }

  func with(tree: Tree, focus: PaneName) -> Tab {
    Tab(id: id, tree: tree, focus: focus, label: label)
  }
}

/// 数字だけの名前は、名前なしに戻す。番号は、アプリが付ける。
func named(_ label: Label) -> Label? {
  let isNumber = label.text.allSatisfy(\.isNumber)
  return isNumber ? nil : label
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
  /// 作業ツリーの Space なら、そのフォルダ。新しいペインは、ここで始まる。
  let folder: Label?

  init(id: SpaceID, name: Label, tabs: [Tab], front: Front, folder: Label? = nil) {
    self.id = id
    self.name = name
    self.tabs = tabs
    self.front = front
    self.folder = folder
  }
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
  /// 前に出ているタブの、全部のペインを閉じる。
  case closeTab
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
  /// どの Space のタブでも、前に出す。
  case shownTab(TabID)
  case renamedTab(TabID, Label?)
  /// Space に名前を付ける。空なら、番号に戻す。
  case renamedSpace(SpaceID, Label)
  /// 動かす前の並びで、この位置の前に置く。
  case movedTab(TabID, Slot)
  case closed(PaneName)
  case focusToward(PaneName, Toward)
  case resized(PaneName, Toward)
  /// プラグインが、新しいタブにペインを開いた。
  case openedTab(SpaceID, PaneName, Attention)
  /// プラグインが、`target` を分けてペインを開いた。
  case openedSplit(PaneName, Axis, PaneName, Attention)
  /// どこにあるペインでも、前に出して、打つ先にする。
  case shownPane(PaneName)
  /// 作業ツリーの Space を作り、そのフォルダで 1 枚開く。
  case newSpaceAt(Label, Label, PaneName)
}

/// 開いたペインを、前に出すか。
enum Attention: Hashable, Sendable {
  case focus, background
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

  /// 画面に出す名前。番号だけなら「Space 1」。
  var title: Label {
    name.text.allSatisfy(\.isNumber) ? Label(text: "Space \(name.text)") : name
  }

  fileprivate func with(tabs: [Tab], front: Front) -> Space {
    Space(id: id, name: name, tabs: tabs, front: front, folder: folder)
  }

  fileprivate func moving(_ id: TabID, to slot: Slot) -> Space {
    guard let tab = tabs.first(where: { $0.id == id }), slot.index <= tabs.count else {
      return self
    }
    let before = tabs.indices.contains(slot.index) ? tabs[slot.index].id : nil
    guard before != id else { return self }
    let rest = tabs.filter { $0.id != id }
    let at = before.flatMap { before in rest.firstIndex { $0.id == before } } ?? rest.count
    return with(tabs: Array(rest[..<at]) + [tab] + Array(rest[at...]), front: front)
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
      return tab.with(tree: tree, focus: focus)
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
    let grown = space.replacing(tab.with(tree: tree, focus: name))
    return (desk.replacing(grown), [.spawn(name), .focus(name)])
  case .close:
    return (desk, space.tab.map { [.close($0.focus)] } ?? [])
  case .closeTab:
    return (desk, (space.tab?.tree.leaves ?? []).map(DeskEffect.close))
  case .ended(let name):
    let next = desk.with(spaces: desk.spaces.map { $0.removing(name) })
    return (next, next.focusing)
  case .focused(let name):
    guard let tab = space.tab, tab.tree.leaves.contains(name), tab.focus != name else {
      return (desk, [])
    }
    return (desk.replacing(space.replacing(tab.with(tree: tab.tree, focus: name))), [])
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
    let next = desk.replacing(space.replacing(tab.with(tree: tab.tree, focus: focus)))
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
  case .shownTab(let id):
    guard let home = desk.spaces.first(where: { $0.tabs.contains { $0.id == id } }) else {
      return (desk, [])
    }
    return reduce(desk.with(front: home.id), .pickedTab(id))
  case .renamedTab(let id, let label):
    let renamed = desk.spaces.map { each in
      each.with(
        tabs: each.tabs.map {
          $0.id == id ? Tab(id: $0.id, tree: $0.tree, focus: $0.focus, label: label) : $0
        }, front: each.front)
    }
    return (desk.with(spaces: renamed), [])
  case .renamedSpace(let id, let label):
    let kept = desk.spaces.first { $0.id == id }
    let name = label.text.isEmpty ? Label(text: "\(id.number)") : label
    let renamed = kept.map {
      Space(id: $0.id, name: name, tabs: $0.tabs, front: $0.front, folder: $0.folder)
    }
    return (renamed.map(desk.replacing) ?? desk, [])
  case .movedTab(let id, let slot):
    return (desk.with(spaces: desk.spaces.map { $0.moving(id, to: slot) }), [])
  case .closed(let name):
    return (desk, desk.panes.contains(name) ? [.close(name)] : [])
  case .focusToward(let from, let toward):
    let homes = desk.spaces.flatMap(\.tabs).filter { $0.tree.leaves.contains(from) }
    guard let home = homes.first, let next = home.tree.neighbor(of: from, toward) else {
      return (desk, [])
    }
    let moved = desk.spaces.map { $0.replacing(home.with(tree: home.tree, focus: next)) }
    let after = desk.with(spaces: moved)
    return (after, after.tab?.id == home.id ? [.focus(next)] : [])
  case .openedTab(let home, let name, let attention):
    guard let target = desk.spaces.first(where: { $0.id == home }) else { return (desk, []) }
    let tab = Tab(id: TabID(number: desk.next.number), tree: .leaf(name), focus: name)
    let isShown = attention == .focus || target.tabs.isEmpty
    let grown = target.with(tabs: target.tabs + [tab], front: isShown ? .tab(tab.id) : target.front)
    let next = desk.replacing(grown).with(
      front: attention == .focus ? home : desk.front, next: desk.next.after)
    return (next, [.spawn(name)] + (next.tab?.id == tab.id ? [.focus(name)] : []))
  case .openedSplit(let target, let axis, let name, let attention):
    let homes = desk.spaces.flatMap(\.tabs).filter { $0.tree.leaves.contains(target) }
    guard let home = homes.first else { return (desk, []) }
    let tree = home.tree.splitting(axis, at: target, new: name)
    let grown = home.with(tree: tree, focus: attention == .focus ? name : home.focus)
    let next = desk.with(spaces: desk.spaces.map { $0.replacing(grown) })
    let isSeen = attention == .focus && next.tab?.id == home.id
    return (next, [.spawn(name)] + (isSeen ? [.focus(name)] : []))
  case .shownPane(let name):
    guard let space = desk.spaces.first(where: { $0.panes.contains(name) }),
      let tab = space.tabs.first(where: { $0.tree.leaves.contains(name) })
    else { return (desk, []) }
    let focused = space.replacing(tab.with(tree: tab.tree, focus: name))
    let shown = focused.with(tabs: focused.tabs, front: .tab(tab.id))
    return (desk.replacing(shown).with(front: space.id), [.focus(name)])
  case .newSpaceAt(let title, let folder, let name):
    let id = SpaceID(number: desk.next.number)
    let tab = Tab(id: TabID(number: desk.next.after.number), tree: .leaf(name), focus: name)
    let made = Space(id: id, name: title, tabs: [tab], front: .tab(tab.id), folder: folder)
    let next = desk.with(spaces: desk.spaces + [made], front: id, next: desk.next.after.after)
    return (next, [.spawn(name), .focus(name)])
  case .resized(let name, let toward):
    let resized = desk.spaces.map { each in
      each.with(
        tabs: each.tabs.map { $0.with(tree: $0.tree.resizing(name, toward), focus: $0.focus) },
        front: each.front)
    }
    return (desk.with(spaces: resized), [])
  }
}
