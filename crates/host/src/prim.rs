//! 生の型を、意味のある型に包む所。作れたものは、いつも正しい。
#![allow(clippy::disallowed_types)]

use std::num::NonZeroU64;

/// つながり 1 本。サーバーが動いている間、重ならない。ペインも、これで指す。
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct Link(NonZeroU64);

/// 回の番号。プラグインごとに 1 から始まるので、会話と組にして使う。
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct TurnNumber(NonZeroU64);

/// プラグインが、返事を待っている頼みに付けた番号。
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct CallId(NonZeroU64);

/// 短い名前（会話の印、確認の印、フォルダの名前）。1〜64 字で、制御文字がない。
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Word(String);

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
