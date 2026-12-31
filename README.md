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
| `crates/host` | Mac 側の小さなサーバー `divterm-next`。`claude` のプラグインと iPhone をつなぐ |
| `phone` | iPhone アプリ（SwiftUI）。一覧・会話・送信・中断・確認への答え |
| `crates/core` | 決まりだけの部分の見本（Rust） |
| `Proofs` | 決まりの証明（Lean 4）。例：「許す」が通るのは、印の付いた iPhone だけ |
| `tools` | コードの形を見る lint と、git のフック |

Mac のアプリ（`mac/`）は最初の形です：横の一覧（`claude` の状態つき）・Space・タブ・分割・最下部の使用量と CPU とメモリ。閉じても中は続き、開き直すと並びと画面が戻ります。Mac を再起動した後は、同じフォルダで端末を起こし直し、前の画面を見せ、`claude` を同じ会話で開き直します。

キーは、今の DivTerm の設定（`~/.config/divterm/config` の `keybind`）を、そのまま読みます。まだない操作の行は、飛ばします。

herdr の道具（`vn`・GitHub のプラグイン）のための口があります。設定に `herdr-compat = true` と書いた時だけ答えます。

- ペインの中に `HERDR_SOCKET_PATH`・`HERDR_BIN_PATH`・`HERDR_PANE_ID`・`HERDR_TAB_ID`・`HERDR_WORKSPACE_ID`・`HERDR_ENV=1` を渡します。親から来た `HERDR_` は消すので、普段の herdr には話しかけません。
- 答える頼み：ペイン・タブ・Space の一覧、タブの名前替え・移動・切替、隣のペインへの移動、大きさ替え、印（`vsmode=on`・`gh=…`）、知らせ、ペインを閉じる。
- `herdr-plugin-ignore` に書いた操作は、何もせず成功を返します。

- `vn` のペイン（印 `vsmode=on`）では、`vsmode-keys-file` のキー表 `vnvim` のキーを、アプリで受けずに nvim へ渡します。Cmd のキーは、nvim が `<D-…>` と読める形（CSI u）で送ります。

- プラグイン：設定の `herdr-plugin = <フォルダ>` の `herdr-plugin.toml` を読みます。操作（キーの `plugin:hd.github.toggle`、`herdr plugin action invoke`）、ペイン（`herdr plugin pane open`・`focus`・`close`）、リンクの式が動きます。イベントは動かしません。
- `tab-number-skip` の名前のタブは、番号を付けず、番号で選ぶ時も数えません。`tab-bar-status-command` の出力を、タブの行の右端に出します（60 秒おき）。
- プラグインの控えは `~/.local/state/divterm-next/scripts/` に置きます。普段の herdr の置き場には書きません。

- 作業ツリー：`⌃B ⇧G`（`new_worktree`）で、打つ先のペインのリポジトリに作業ツリーを足し、その Space を開きます。置き場は設定の `worktree-directory`、ブランチは `worktree/<名前>`。消すのは、git の命令で。
- 新しいペインは、今いるフォルダで始まります。

- コピー（⌘C）・貼り付け（⌘V）・全選択（⌘A）、タブを閉じる（⌥⌘W）、ペインの拡大（⇧⌘Z）、字の大きさ（⌘＋・⌘−・⌘0）。

- 日本語の変換中の字は、カーソルの所に下線つきで出ます。

### Mac の再起動で確かめること

本当の再起動は、まだ通していません（プロセスを全部止めて起こし直す試しは通っています）。再起動する時は、次を見ます。

1. 再起動の前に、`~/Applications/DivTerm Next.app` で、`claude` を 1 枚と、シェルを 1 枚開いておく。`claude` には 1 度話しかけておく（話していない会話は、開き直せません）。
2. 再起動の後、アプリを開く。Space・タブ・分割の並びが同じか。
3. シェルのペインに、前の画面が出て、同じフォルダにいるか。
4. `claude` のペインが、同じ会話で開き直っているか（前のやり取りが読める）。
5. iPhone のアプリを開き、一覧に同じ `claude` が出るか。

まだないもの：右クリックの行き先、作業ツリーの一覧と削除、検索、名前替えの画面。再起動の後、プラグインのペインは、同じ入口で開き直します。

## 使う

要るもの：Apple silicon の Mac、[rustup](https://rustup.rs)、[elan](https://github.com/leanprover/elan)、Xcode、Apple ID（無料でよい）、Mac と iPhone の両方に Tailscale。

```sh
git config core.hooksPath tools/git-hooks
cargo build --release
phone/install                          # つないだ iPhone に入れる
target/release/divterm-next pair       # QR が出る。iPhone のカメラで読む
target/release/divterm-next claude     # iPhone から見える claude を始める
target/release/divterm-next shell      # iPhone から見える端末を始める（nvim なら shell nvim）
mac/install                            # Mac のアプリを ~/Applications/DivTerm Next.app に置く
```

- `pair` に `--can-allow` を付けると、その iPhone から「許可」も押せます。付けなければ、断ることだけができます。
- `shell` で始めた端末は、PC の窓を閉じても中が続きます。`list` で名前を見て、`attach <名前>` で戻ります。
- iPhone は、‹ で戻る 1 本道です。ペイン → タブの一覧 → Space の一覧。一覧の下の「＋ タブ」「＋ Space」で開き、⋯ の「このペインを閉じる」で閉じます。Mac のアプリが開いていれば、その Space とタブの並びが、そのまま出ます。
- 下の点は、同じタブのペイン。押すと移ります。`claude` のペインは会話で開き、上の「会話｜端末」で替えられます。
- 端末は、押すと iPhone の鍵盤が出ます。その上の帯に、esc・⇥・ctrl・⌥・⌘・矢印。ctrl・⌥・⌘ は、押してから次の 1 字を打ちます。
- 通知は、許可・質問・計画を待つ時と、回が終わった時。回が終わった知らせは、Mac を 2 分触っていない時だけ送ります。
- Mac のアプリの背景は、窓の全体に 1 枚です。横の一覧・タブの行・端末・下の行は、同じ色の上に乗ります。タイトルバーはなく、タブの行が一番上です。`~/.config/divterm/config` の `background-opacity`（0.2〜1、なければ 0.95）と `background-blur = false` で変えます。横の一覧の幅は、右の境目を引いて変えます。
- 字は、Ghostty と同じ JetBrains Mono の 13 です。記号は Symbols Nerd Font から取ります。どちらもアプリの中に持ち、Mac には足しません（`mac/Sources/Edge/Fonts`。ライセンスの文も同じ所）。`font-family` と `font-size` で変えます。
- アプリの外で始めた端末（`divterm-next shell`、iPhone から開いたもの）も、Mac のアプリに新しいタブとして出ます。
- キーは、herdr の設定（`~/.config/herdr/config.toml` の `[keys]`）と同じ割り当てが既定です。⌘K で画面を消し、⌘⌥R で Space に名前を付けます。横の一覧の Space の下に、ブランチと変更の数が出ます。
- まだない操作：端末の中の検索（⌘F）。
- Tailscale の決まり（ACL）を絞っている時は、iPhone から Mac の `tcp:47160` を通します。
- Mac のファイアウォールが入の時は、サーバーの実行ファイルを通します（置き場ごと）。通していないと、つながったように見えて何も届きません。`mac/install` が、要る命令を出します。
- ペインを閉じると、中のプログラムは、子まで終わります。合図を聞かないものは、6 秒ほどで止めます。
- 通知は [Bark](https://bark.day.app)。iPhone に Bark を入れ、出ている鍵で `divterm-next notify setup <鍵>`。暗号をかけ、会話の文は入れません。送るのは、iPhone のアプリを閉じている間に `claude` が待ち始めた時だけです。
- 無料の Apple ID で入れたアプリは、7 日で開かなくなります。`phone/install` をもう 1 度走らせると、続きが使えます。
- 確かめる時は `tools/lint.py --deep`（形・clippy・証明）。

## 作り方の決まり

- 生の数字と文字列は、意味のある型に包む。
- ありえない状態は、型で作れなくする。
- 状態の移り変わりは「状態を受けて、次の状態を返す」関数にし、決まりを Lean で証明する。

くわしくは [CLAUDE.md](CLAUDE.md) と [`tools/lint.py`](tools/lint.py)。前の作りで分かった癖と失敗は [FACTS.md](FACTS.md)。
