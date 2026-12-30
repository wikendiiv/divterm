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

/// プラグインのペインを、どこに開くか。
enum Placement: Hashable, Sendable {
  case tab, split
}

/// プラグインが開けるペイン。
struct Entry: Hashable, Sendable {
  let id: Label
  let placement: Placement
  let command: [Label]
}

/// プラグインの操作。決まった命令を、そのまま動かす。
struct Deed: Hashable, Sendable {
  let id: Label
  let command: [Label]
}

/// 式に合うリンクを押したら、操作を動かす。
struct LinkRule: Hashable, Sendable {
  let pattern: Label
  let deed: Label
}

/// herdr のプラグイン（`herdr-plugin.toml`）。
struct Plugin: Hashable, Sendable {
  let id: Label
  let root: Label
  let deeds: [Deed]
  let entries: [Entry]
  let links: [LinkRule]
}

/// 操作を頼まれた時に、どうするか。
enum Calling: Hashable, Sendable {
  /// 何もせず、成功を返す。
  case skip
  case run(Plugin, Deed)
  case unknown
}

/// 設定で決まる、道具との付き合い方。
struct Manners: Hashable, Sendable {
  let compat: Compat
  /// 頼まれても、何もせず成功を返す操作（`hd.keytable.sync`）。
  let ignored: Set<Label>
  let plugins: [Plugin]
  /// この名前のタブは、番号を付けず、番号で選ぶ時も数えない（`GitHub`）。
  let skipped: Label?
  /// タブの行の右端に出す文を作る命令。
  let status: Label?

  static let usual = Manners(compat: .off, ignored: [], plugins: [], skipped: nil, status: nil)

  /// `<プラグイン>.<操作>` を探す。飛ばす名前が先。
  func calling(_ name: Label) -> Calling {
    if ignored.contains(name) { return .skip }
    let found = plugins.flatMap { plugin in
      plugin.deeds.filter { Label(text: "\(plugin.id.text).\($0.id.text)") == name }.map {
        Calling.run(plugin, $0)
      }
    }
    return found.first ?? .unknown
  }

  /// 番号で数えるタブ。
  func counted(_ tabs: [Tab]) -> [Tab] {
    tabs.filter { $0.label == nil || $0.label != skipped }
  }
}
