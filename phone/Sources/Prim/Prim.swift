import Foundation

/// 生の型を、意味のある型に包む所。

struct PaneID: Hashable, Sendable {
  let number: UInt64
}

/// 画面に出す文。
struct Label: Hashable, Sendable {
  let text: String
  static let empty = Label(text: "")
}

/// 端末の大きさ。桁も行も 1〜1000。
struct TermSize: Hashable, Sendable {
  let cols: Int
  let rows: Int

  init?(cols: Int, rows: Int) {
    guard (1...1000).contains(cols), (1...1000).contains(rows) else { return nil }
    self.cols = cols
    self.rows = rows
  }
}

/// 端末を流れるバイト列。
struct Bytes: Hashable, Sendable {
  let data: Data

  /// 押してある鍵を、次の 1 字に効かせる。control は上の 3 ビットを落とす。option は前に ESC を置く。command は、Mac のアプリと同じ CSI u の形。
  func armed(_ armed: Armed) -> Bytes {
    switch armed {
    case .none: return self
    case .option: return Bytes(data: Data([0x1b]) + data)
    case .command:
      guard data.count == 1, let byte = data.first else { return self }
      return Bytes(data: Data("\u{1b}[\(byte);9u".utf8))
    case .control:
      guard data.count == 1, let byte = data.first, byte >= 0x40, byte < 0x7f else { return self }
      return Bytes(data: Data([byte & 0x1f]))
    }
  }
}

/// 会話の印。回の番号は、これと組にして使う。
struct TalkKey: Hashable, Sendable {
  let text: String
}

struct TurnNumber: Hashable, Sendable {
  let number: UInt64
}

struct AskID: Hashable, Sendable {
  let text: String
}

struct SayID: Hashable, Sendable {
  let text: String

  static func fresh() -> SayID {
    SayID(text: UUID().uuidString.lowercased())
  }
}

/// 0〜100。
struct Percent: Hashable, Sendable {
  let value: Int

  init?(_ raw: Int) {
    guard (0...100).contains(raw) else { return nil }
    value = raw
  }
}

/// 0.1 GiB を 1 と数えた、メモリの量。
struct Tenths: Hashable, Sendable {
  let count: Int

  var text: String { "\(count / 10).\(count % 10)" }
}

/// 1970 年からのミリ秒。
struct Moment: Hashable, Sendable {
  let millis: Int64
}

/// つなぐ相手と合言葉。QR の `divterm://<番地>:<口>/<合言葉>` から作る。
struct Pairing: Hashable, Sendable {
  let host: String
  let port: UInt16
  let token: String

  init?(link: String) {
    guard let url = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
      url.scheme == "divterm", let host = url.host, let port = url.port,
      let port = UInt16(exactly: port)
    else { return nil }
    let token = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    guard token.count == 64, token.allSatisfy(\.isHexDigit) else { return nil }
    self.host = host
    self.port = port
    self.token = token
  }

  var link: String { "divterm://\(host):\(port)/\(token)" }
}
