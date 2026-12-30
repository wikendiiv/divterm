/// サーバーから聞いた、机の外の様子。

/// `claude` の様子。
enum Work: Hashable, Sendable {
  case working, waiting, done, stopped, failed, idle
}

/// 最下部に出すもの。分からないものは、出さない。
struct Board: Hashable, Sendable {
  let works: [PaneName: Work]
  let usage: Label
  let vitals: Label
  let phones: Label

  static let empty = Board(
    works: [:], usage: Label(text: ""), vitals: Label(text: ""), phones: Label(text: ""))

  func with(
    works: [PaneName: Work]? = nil, usage: Label? = nil, vitals: Label? = nil, phones: Label? = nil
  ) -> Board {
    Board(
      works: works ?? self.works, usage: usage ?? self.usage, vitals: vitals ?? self.vitals,
      phones: phones ?? self.phones)
  }
}
