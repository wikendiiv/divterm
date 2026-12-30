//! 回を止める遷移。決まりは `Proofs/Turn.lean` で証明する。

use crate::prim::{TalkId, TurnNumber};

/// 会話と番号の組。番号だけで止めると、別の会話の回を止めうる。
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Turn {
    pub talk: TalkId,
    pub number: TurnNumber,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum State {
    Idle,
    Busy(Turn),
    Stopping(Turn),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Event {
    Began(Turn),
    Ended(Turn),
    /// 人が、画面に出ていた回を止めた。
    Stop(Turn),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Order {
    Nothing,
    Abort(Turn),
}

/// 証明：Turn.stops_only_seen、Turn.stops_once
#[must_use]
pub fn step(state: State, event: Event) -> (State, Order) {
    match (state, event) {
        (_, Event::Began(turn)) => (State::Busy(turn), Order::Nothing),
        (State::Busy(now), Event::Stop(seen)) if now == seen => {
            (State::Stopping(now), Order::Abort(now))
        }
        (State::Busy(now) | State::Stopping(now), Event::Ended(turn)) if now == turn => {
            (State::Idle, Order::Nothing)
        }
        (State::Idle | State::Busy(_) | State::Stopping(_), Event::Ended(_) | Event::Stop(_)) => {
            (state, Order::Nothing)
        }
    }
}
