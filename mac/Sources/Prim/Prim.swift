import Foundation

/// 生の型を、意味のある型に包む所。

/// ペインの名前。預かり役の口の名前と同じ。英数字と `-` で、24 字まで。
struct PaneName: Hashable, Sendable, Codable {
  let text: String

  init?(text: String) {
    let plain = text.unicodeScalars.allSatisfy {
      $0.isASCII && ($0.properties.isAlphabetic || $0.properties.numericType != nil || $0 == "-")
    }
    guard (1...24).contains(text.count), plain else { return nil }
    self.text = text
  }
}

struct TabID: Hashable, Sendable, Codable {
  let number: Int
}

struct SpaceID: Hashable, Sendable, Codable {
  let number: Int
}

/// 次に配る番号。
struct Serial: Hashable, Sendable, Codable {
  let number: Int

  var after: Serial { Serial(number: number + 1) }
}

/// 画面に出す文。
struct Label: Hashable, Sendable, Codable {
  let text: String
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
}
