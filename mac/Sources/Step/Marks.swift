/// 道具が付ける印（`vsmode=on`、`gh=…`）と、設定で決まる振る舞い。

/// 印 1 つ。値がなければ、外す。
struct Mark: Hashable, Sendable {
  let key: Label
  let value: Label?
}

struct Marks: Hashable, Sendable {
  let panes: [PaneName: [Label: Label]]
  let spaces: [SpaceID: [Label: Label]]

  static let empty = Marks(panes: [:], spaces: [:])

  private static func applied(_ marks: [Mark], to old: [Label: Label]) -> [Label: Label] {
    marks.reduce(old) { kept, mark in
      kept.filter { $0.key != mark.key }.merging(mark.value.map { [mark.key: $0] } ?? [:]) { $1 }
    }
  }

  func marking(pane: PaneName, _ marks: [Mark]) -> Marks {
    let next = Self.applied(marks, to: panes[pane] ?? [:])
    return Marks(
      panes: panes.filter { $0.key != pane }.merging([pane: next]) { $1 }, spaces: spaces)
  }

  func marking(space: SpaceID, _ marks: [Mark]) -> Marks {
    let next = Self.applied(marks, to: spaces[space] ?? [:])
    return Marks(
      panes: panes, spaces: spaces.filter { $0.key != space }.merging([space: next]) { $1 })
  }

  /// 閉じたペインの印を、捨てる。
  func keeping(_ alive: [PaneName]) -> Marks {
    Marks(panes: panes.filter { alive.contains($0.key) }, spaces: spaces)
  }
}

/// herdr の道具に答えるか。
enum Compat: Hashable, Sendable {
  case on, off
}

/// 設定で決まる、道具との付き合い方。
struct Manners: Hashable, Sendable {
  let compat: Compat
  /// 頼まれても、何もせず成功を返す操作（`hd.keytable.sync`）。
  let ignored: Set<Label>

  static let usual = Manners(compat: .off, ignored: [])
}
