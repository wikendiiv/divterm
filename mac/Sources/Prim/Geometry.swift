/// 分けた所の取り分と、ペインの場所。隣を探すのと、境目を動かすのに使う。

/// 分けた所の、前の側の取り分。百分率で 10〜90。
struct Share: Hashable, Sendable, Codable {
  let percent: Int

  static let half = Share(checked: 50)

  private init(checked: Int) { percent = checked }

  init?(percent: Int) {
    guard (10...90).contains(percent) else { return nil }
    self.percent = percent
  }

  /// 5 ずつ動かす。端では止まる。
  var wider: Share { Share(checked: min(percent + 5, 90)) }
  var narrower: Share { Share(checked: max(percent - 5, 10)) }
}

/// 向き。
enum Toward: Hashable, Sendable {
  case left, right, up, down

  init?(name: String) {
    let names: [String: Toward] = ["left": .left, "right": .right, "up": .up, "down": .down]
    guard let found = names[name] else { return nil }
    self = found
  }
}

/// 線の上の区間。隣り合うペインの辺が必ず一致するように、整数で持つ。
struct Span: Hashable, Sendable {
  let from: Int
  let to: Int

  static let whole = Span(from: 0, to: 1_000_000)

  func cut(_ share: Share) -> (Span, Span) {
    let at = from + (to - from) * share.percent / 100
    return (Span(from: from, to: at), Span(from: at, to: to))
  }

  func overlaps(_ other: Span) -> Bool { from < other.to && other.from < to }
}

/// ペインの場所。
struct Area: Hashable, Sendable {
  let across: Span
  let down: Span

  static let whole = Area(across: .whole, down: .whole)

  func cutAcross(_ share: Share) -> (Area, Area) {
    let (one, other) = across.cut(share)
    return (Area(across: one, down: down), Area(across: other, down: down))
  }

  func cutDown(_ share: Share) -> (Area, Area) {
    let (one, other) = down.cut(share)
    return (Area(across: across, down: one), Area(across: across, down: other))
  }

  /// `other` が、その向きで辺を接している。
  func touches(_ other: Area, _ toward: Toward) -> Bool {
    switch toward {
    case .right: across.to == other.across.from && down.overlaps(other.down)
    case .left: across.from == other.across.to && down.overlaps(other.down)
    case .down: down.to == other.down.from && across.overlaps(other.across)
    case .up: down.from == other.down.to && across.overlaps(other.across)
    }
  }
}

/// 並びの中の位置。0 から数える。
struct Slot: Hashable, Sendable {
  let index: Int

  init?(index: Int) {
    guard (0...999).contains(index) else { return nil }
    self.index = index
  }
}
