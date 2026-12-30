//! 生の型を、意味のある型に包む所。作れたものは、いつも正しい。
#![allow(clippy::disallowed_types)]

use std::num::NonZeroU64;

/// つながり 1 本。サーバーが動いている間、重ならない。ペインも、これで指す。
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct Link(NonZeroU64);

/// つながっているものの数。
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Count(usize);

impl Count {
    #[must_use]
    pub fn of<Item>(items: impl Iterator<Item = Item>) -> Count {
        Count(items.count())
    }

    #[must_use]
    pub fn number(self) -> usize {
        self.0
    }
}

/// 回の番号。プラグインごとに 1 から始まるので、会話と組にして使う。
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct TurnNumber(NonZeroU64);

/// プラグインが、返事を待っている頼みに付けた番号。
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct CallId(NonZeroU64);

/// 短い名前（会話の印、確認の印、フォルダの名前）。1〜64 字で、制御文字がない。
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Word(String);

/// 端末を流れるバイト列。空ではない。
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Bytes(Vec<u8>);

/// 端末の大きさ。桁も行も 1〜1000。
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Size {
    cols: u16,
    rows: u16,
}

/// 中を読まずに運ぶ JSON。1 行に収まっている。
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Json(String);

const LONGEST_WORD: usize = 64;

impl Link {
    #[must_use]
    pub fn new(raw: u64) -> Option<Link> {
        NonZeroU64::new(raw).map(Link)
    }

    #[must_use]
    pub fn number(self) -> u64 {
        self.0.get()
    }
}

impl TurnNumber {
    #[must_use]
    pub fn new(raw: u64) -> Option<TurnNumber> {
        NonZeroU64::new(raw).map(TurnNumber)
    }

    #[must_use]
    pub fn number(self) -> u64 {
        self.0.get()
    }
}

impl CallId {
    #[must_use]
    pub fn new(raw: u64) -> Option<CallId> {
        NonZeroU64::new(raw).map(CallId)
    }

    #[must_use]
    pub fn number(self) -> u64 {
        self.0.get()
    }
}

impl Word {
    #[must_use]
    pub fn new(raw: &str) -> Option<Word> {
        let count = raw.chars().count();
        let is_formed = (1..=LONGEST_WORD).contains(&count) && !raw.chars().any(char::is_control);
        is_formed.then(|| Word(raw.to_owned()))
    }

    /// 長い名前は、頭を残す。
    #[must_use]
    pub fn cut(raw: &str) -> Option<Word> {
        let kept: String = raw
            .chars()
            .filter(|letter| !letter.is_control())
            .take(LONGEST_WORD)
            .collect();
        Word::new(&kept)
    }

    #[must_use]
    pub fn text(&self) -> &str {
        &self.0
    }

    /// 引用符で囲んだ形。
    #[must_use]
    pub fn quoted(&self) -> Json {
        Json::of(&serde_json::Value::String(self.0.clone()))
    }
}

impl Bytes {
    #[must_use]
    pub fn new(raw: Vec<u8>) -> Option<Bytes> {
        (!raw.is_empty()).then_some(Bytes(raw))
    }

    #[must_use]
    pub fn raw(&self) -> &[u8] {
        &self.0
    }

    /// 終わりの 256 KiB ほどを残す。切るのは、かたまりの境目。
    #[must_use]
    pub fn keep_last(chunks: Vec<Bytes>) -> Vec<Bytes> {
        const MOST: usize = 256 * 1024;
        let total: usize = chunks.iter().map(|chunk| chunk.0.len()).sum();
        let mut over = total.saturating_sub(MOST);
        chunks
            .into_iter()
            .skip_while(|chunk| {
                let drop = over > 0;
                over = over.saturating_sub(chunk.0.len());
                drop
            })
            .collect()
    }
}

impl Size {
    const MOST: u16 = 1000;

    #[must_use]
    pub fn new(cols: u16, rows: u16) -> Option<Size> {
        let is_fine = |count: u16| (1..=Size::MOST).contains(&count);
        (is_fine(cols) && is_fine(rows)).then_some(Size { cols, rows })
    }

    #[must_use]
    pub fn cols(self) -> u16 {
        self.cols
    }

    #[must_use]
    pub fn rows(self) -> u16 {
        self.rows
    }
}

impl Json {
    #[must_use]
    pub fn of(value: &serde_json::Value) -> Json {
        Json(value.to_string())
    }

    #[must_use]
    pub fn text(&self) -> &str {
        &self.0
    }
}
