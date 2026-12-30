# DivTerm

Mac で [Claude Code](https://code.claude.com/docs) を何枚も並べて動かし、席を離れても iPhone から続きができるターミナル。

> [!NOTE]
> 作り始めたばかりで、まだ使えません。作る人が、自分の Mac と iPhone で使うためのものです。

## 目指す形

- **iPhone アプリ**：待っている `claude` が一目で分かる。会話を読み、日本語で送り、回を止め、質問に答えられる。シェルと `nvim` も開ける。
- **Mac アプリ**：分割・タブ・Space。閉じても、新しい版にしても、中のプログラムは止まらない。
- **外に出さない**：iPhone と Mac は、[Tailscale](https://tailscale.com) の中で直につながる。間に入るサーバーはない。

できたと言える線は [GOAL.md](GOAL.md)、iPhone アプリの見た目は [phone/DESIGN.md](phone/DESIGN.md)。

## 今あるもの

| 場所 | 中身 |
|---|---|
| `crates/core` | 決まりだけの部分（Rust）。通信も時計も触らない |
| `Proofs` | その決まりの証明（Lean 4） |
| `phone` | iPhone アプリ（SwiftUI）。今は見た目の決まりだけ |
| `tools` | コードの形を見る lint と、git のフック |

## 組み立てる

要るもの：Apple silicon の Mac、[rustup](https://rustup.rs)、[elan](https://github.com/leanprover/elan)。iPhone に入れるには、Xcode と Apple ID（無料でよい）。

```sh
git config core.hooksPath tools/git-hooks
cargo build
lake build
tools/lint.py --deep   # 形・clippy・証明をまとめて見る
```

無料の Apple ID で iPhone に入れたアプリは、7 日で開かなくなります。入れ直すと続きが使えます。

## 作り方の決まり

- 生の数字と文字列は、意味のある型に包む。
- ありえない状態は、型で作れなくする。
- 状態の移り変わりは「状態を受けて、次の状態を返す」関数にし、決まりを Lean で証明する。

くわしくは [CLAUDE.md](CLAUDE.md) と [`tools/lint.py`](tools/lint.py)。前の作りで分かった癖と失敗は [FACTS.md](FACTS.md)。
