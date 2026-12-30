//! 生の型を、意味のある型に包む所。作れたものは、いつも正しい。
#![allow(clippy::disallowed_types)]

use std::num::NonZeroU64;

/// `claude` の会話。シェルに打つので、小文字の UUID の形だけを受ける。
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct TalkId(u128);

/// 回の番号。プラグインごとに 1 から始まるので、これだけでは回を指せない。
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct TurnNumber(NonZeroU64);

const DASHES: [usize; 4] = [8, 13, 18, 23];
const LENGTH: usize = 36;

impl TalkId {
    #[must_use]
    pub fn parse(raw: &str) -> Option<TalkId> {
        let is_formed = raw.len() == LENGTH
            && raw.bytes().enumerate().all(|(at, byte)| {
                if DASHES.contains(&at) {
                    byte == b'-'
                } else {
                    matches!(byte, b'0'..=b'9' | b'a'..=b'f')
                }
            });
        if !is_formed {
            return None;
        }
        u128::from_str_radix(&raw.replace('-', ""), 16)
            .ok()
            .map(TalkId)
    }
}

impl TurnNumber {
    #[must_use]
    pub fn new(raw: u64) -> Option<TurnNumber> {
        NonZeroU64::new(raw).map(TurnNumber)
    }
}
