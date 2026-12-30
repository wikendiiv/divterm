/// git の作業ツリーの、名前の決め方。herdr と同じ形にする。

/// 新しい作業ツリーの、最初に入れておくブランチの名前（`worktree/calm-cloud-0009`）。
func suggestedBranch(seed: Serial) -> Label {
  let adjectives = ["brave", "calm", "clear", "green", "lucky", "quiet", "rapid", "silver"]
  let nouns = ["river", "cloud", "field", "forest", "harbor", "meadow", "stone", "valley"]
  let number = max(seed.number, 0)
  let suffix = String(number & 0xffff, radix: 16)
  let padded = String(repeating: "0", count: 4 - suffix.count) + suffix
  let adjective = adjectives[number % adjectives.count]
  let noun = nouns[number / adjectives.count % nouns.count]
  return Label(text: "worktree/\(adjective)-\(noun)-\(padded)")
}

/// ブランチの名前から作る、作業ツリーのフォルダの名前。英数字以外の続きを `-` 1 つにする。
func directoryName(branch: Label) -> Label {
  let words = branch.text.unicodeScalars.split {
    !($0.isASCII && ($0.properties.isAlphabetic || $0.properties.numericType != nil))
  }
  let joined = words.map { "\(String.UnicodeScalarView($0))" }.joined(separator: "-").lowercased()
  return Label(text: words.isEmpty ? "worktree" : joined)
}

/// 作業ツリーを置く道：`<置き場>/<リポジトリの名前>/<フォルダの名前>`。
func checkout(base: Label, repository: Label, branch: Label) -> Label {
  Label(text: "\(base.text)/\(repository.text)/\(directoryName(branch: branch).text)")
}
