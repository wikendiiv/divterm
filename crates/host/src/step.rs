//! サーバーの遷移。プラグインと iPhone から来たことを受けて、次の状態と、送るものを返す。
//! 決まりは `Proofs/Host.lean` で証明する。

use crate::prim::{CallId, Json, Link, TurnNumber, Word};

/// その iPhone に許したこと。
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Grant {
    Read,
    Type,
    Allow,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AskKind {
    Permit,
    Question,
    Plan,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Choice {
    Allow,
    Deny,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Passage {
    Through,
    Held,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Doing {
    Busy,
    Waiting,
    Idle,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Ended {
    Never,
    Done,
    Stopped,
    Failed,
}

/// 一覧に出す様子。
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Status {
    Working,
    Approval,
    Question,
    Plan,
    Done,
    Stopped,
    Failed,
    Idle,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Ask {
    pub id: Word,
    pub kind: AskKind,
    pub body: Json,
}

/// 会話の終わりの所。書いている途中の文と、今の会話・回。
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Tail {
    pub live: Json,
    pub talk: Word,
    pub turn: Option<TurnNumber>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Whole {
    Fresh,
    More,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Message {
    pub whole: Whole,
    pub items: Vec<Json>,
    pub tail: Option<Tail>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum News {
    Hello(Doing, Ended),
    Now(Doing),
    Began,
    Ended(Ended),
    Switched,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Typed {
    Say(Json),
    Retry(Json),
    Forget(Json),
    Stop(Word, TurnNumber),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Event {
    PluginJoined(Link, Word),
    PluginLeft(Link),
    Told(Link, News),
    Chatted(Link, Message),
    Asked(Link, Option<CallId>, Vec<Ask>),
    Measured(Json),
    /// Mac の CPU とメモリ。
    Felt(Json),
    PhoneJoined(Link, Grant),
    PhoneLeft(Link),
    Watched {
        phone: Link,
        pane: Link,
    },
    Typed {
        phone: Link,
        pane: Link,
        typed: Typed,
    },
    Answered {
        phone: Link,
        pane: Link,
        ask: Word,
        choice: Choice,
        body: Json,
    },
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Order {
    Welcome,
    Heard(CallId),
    Say(Json),
    Retry(Json),
    Forget(Json),
    Stop(Word, TurnNumber),
    Answer(Json),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Row {
    pub pane: Link,
    pub folder: Word,
    pub status: Status,
    pub asks: Vec<Ask>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Note {
    Hello(Grant),
    Panes(Vec<Row>),
    Chat(Link, Message),
    Usage(Json),
    Vitals(Json),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Send {
    Plugin(Link, Order),
    Phone(Link, Note),
}

#[derive(Clone, Debug)]
struct Pane {
    link: Link,
    folder: Word,
    doing: Doing,
    ended: Ended,
    asks: Vec<Ask>,
    items: Vec<Json>,
    tail: Option<Tail>,
}

#[derive(Clone, Copy, Debug)]
struct Phone {
    link: Link,
    grant: Grant,
    watching: Option<Link>,
}

#[derive(Clone, Debug, Default)]
pub struct State {
    panes: Vec<Pane>,
    phones: Vec<Phone>,
    usage: Option<Json>,
    vitals: Option<Json>,
}

/// スマホで数十画面分。これより古い行は、覚えない。
const MOST_ITEMS: Kept = Kept::Last400;

#[derive(Clone, Copy)]
enum Kept {
    Last400,
}

impl Pane {
    fn told(self, news: News) -> Pane {
        match news {
            News::Hello(doing, ended) => Pane {
                doing,
                ended,
                ..self
            },
            News::Now(doing) => Pane { doing, ..self },
            News::Began => Pane {
                doing: Doing::Busy,
                ..self
            },
            News::Ended(ended) => Pane {
                doing: Doing::Idle,
                ended,
                ..self
            },
            News::Switched => Pane {
                asks: Vec::new(),
                items: Vec::new(),
                tail: None,
                ended: Ended::Never,
                ..self
            },
        }
    }

    fn heard(self, message: &Message) -> Pane {
        let before = match message.whole {
            Whole::Fresh => Vec::new(),
            Whole::More => self.items,
        };
        let all: Vec<Json> = before
            .into_iter()
            .chain(message.items.iter().cloned())
            .collect();
        let most = match MOST_ITEMS {
            Kept::Last400 => 400,
        };
        let items = all
            .iter()
            .skip(all.len().saturating_sub(most))
            .cloned()
            .collect();
        let tail = message.tail.clone().or(self.tail);
        Pane {
            items,
            tail,
            ..self
        }
    }

    fn status(&self) -> Status {
        match (
            self.asks.first().map(|ask| ask.kind),
            self.doing,
            self.ended,
        ) {
            (Some(AskKind::Permit), _, _) | (None, Doing::Waiting, _) => Status::Approval,
            (Some(AskKind::Question), _, _) => Status::Question,
            (Some(AskKind::Plan), _, _) => Status::Plan,
            (None, Doing::Busy, _) => Status::Working,
            (None, Doing::Idle, Ended::Done) => Status::Done,
            (None, Doing::Idle, Ended::Stopped) => Status::Stopped,
            (None, Doing::Idle, Ended::Failed) => Status::Failed,
            (None, Doing::Idle, Ended::Never) => Status::Idle,
        }
    }

    fn row(&self) -> Row {
        Row {
            pane: self.link,
            folder: self.folder.clone(),
            status: self.status(),
            asks: self.asks.clone(),
        }
    }

    fn whole(&self) -> Message {
        Message {
            whole: Whole::Fresh,
            items: self.items.clone(),
            tail: self.tail.clone(),
        }
    }
}

impl State {
    fn rows(&self) -> Vec<Row> {
        self.panes.iter().map(Pane::row).collect()
    }

    fn to_all(&self, note: &Note) -> Vec<Send> {
        self.phones
            .iter()
            .map(|phone| Send::Phone(phone.link, note.clone()))
            .collect()
    }

    fn rows_to_all(&self) -> Vec<Send> {
        self.to_all(&Note::Panes(self.rows()))
    }

    fn pane(&self, link: Link) -> Option<&Pane> {
        self.panes.iter().find(|pane| pane.link == link)
    }

    fn grant(&self, link: Link) -> Grant {
        let phone = self.phones.iter().find(|phone| phone.link == link);
        phone.map_or(Grant::Read, |phone| phone.grant)
    }

    fn change(self, link: Link, turn: impl Fn(Pane) -> Pane) -> State {
        let panes = self
            .panes
            .into_iter()
            .map(|pane| if pane.link == link { turn(pane) } else { pane })
            .collect();
        State { panes, ..self }
    }
}

/// 確認への答えを、通すか。許すのは、印の付いた iPhone だけ。質問に答えるのは、打てる iPhone なら通す。
///
/// 証明：Host.allows_only_granted、Host.reader_sends_nothing、Host.can_always_deny
#[must_use]
pub fn gate(grant: Grant, kind: AskKind, choice: Choice) -> Passage {
    match (grant, kind, choice) {
        (Grant::Type | Grant::Allow, _, Choice::Deny)
        | (Grant::Type, AskKind::Question, Choice::Allow)
        | (Grant::Allow, _, Choice::Allow) => Passage::Through,
        (Grant::Read, _, _) | (Grant::Type, AskKind::Permit | AskKind::Plan, Choice::Allow) => {
            Passage::Held
        }
    }
}

/// 証明：Host.allows_only_granted、Host.reader_sends_nothing
#[must_use]
pub fn step(state: State, event: Event) -> (State, Vec<Send>) {
    match event {
        Event::PluginJoined(link, folder) => {
            let pane = Pane {
                link,
                folder,
                doing: Doing::Idle,
                ended: Ended::Never,
                asks: Vec::new(),
                items: Vec::new(),
                tail: None,
            };
            let panes = state
                .panes
                .into_iter()
                .filter(|old| old.link != link)
                .chain([pane])
                .collect();
            let next = State { panes, ..state };
            let sends = [Send::Plugin(link, Order::Welcome)]
                .into_iter()
                .chain(next.rows_to_all())
                .collect();
            (next, sends)
        }
        Event::PluginLeft(link) => {
            let panes = state
                .panes
                .into_iter()
                .filter(|pane| pane.link != link)
                .collect();
            let unwatch = |phone: Phone| Phone {
                watching: phone.watching.filter(|seen| *seen != link),
                ..phone
            };
            let phones = state.phones.into_iter().map(unwatch).collect();
            let next = State {
                panes,
                phones,
                ..state
            };
            let sends = next.rows_to_all();
            (next, sends)
        }
        Event::Told(link, news) => {
            let next = state.change(link, |pane| pane.told(news));
            let sends = next.rows_to_all();
            (next, sends)
        }
        Event::Chatted(link, message) => {
            let next = state.change(link, |pane| pane.heard(&message));
            let watching = next
                .phones
                .iter()
                .filter(|phone| phone.watching == Some(link));
            let sends = watching
                .map(|phone| Send::Phone(phone.link, Note::Chat(link, message.clone())))
                .collect();
            (next, sends)
        }
        Event::Asked(link, call, asks) => {
            let next = state.change(link, |pane| Pane {
                asks: asks.clone(),
                ..pane
            });
            let heard = call.map(|call| Send::Plugin(link, Order::Heard(call)));
            let sends = heard.into_iter().chain(next.rows_to_all()).collect();
            (next, sends)
        }
        Event::Measured(usage) => {
            let sends = state.to_all(&Note::Usage(usage.clone()));
            (
                State {
                    usage: Some(usage),
                    ..state
                },
                sends,
            )
        }
        Event::Felt(vitals) => {
            let sends = state.to_all(&Note::Vitals(vitals.clone()));
            (
                State {
                    vitals: Some(vitals),
                    ..state
                },
                sends,
            )
        }
        Event::PhoneJoined(link, grant) => {
            let phone = Phone {
                link,
                grant,
                watching: None,
            };
            let phones = state
                .phones
                .into_iter()
                .filter(|old| old.link != link)
                .chain([phone])
                .collect();
            let next = State { phones, ..state };
            let usage = next.usage.clone().map(Note::Usage);
            let vitals = next.vitals.clone().map(Note::Vitals);
            let known = usage.into_iter().chain(vitals);
            let notes = [Note::Hello(grant), Note::Panes(next.rows())]
                .into_iter()
                .chain(known);
            let sends = notes.map(|note| Send::Phone(link, note)).collect();
            (next, sends)
        }
        Event::PhoneLeft(link) => {
            let phones = state
                .phones
                .into_iter()
                .filter(|phone| phone.link != link)
                .collect();
            (State { phones, ..state }, Vec::new())
        }
        Event::Watched { phone, pane } => {
            let watch = |each: Phone| {
                if each.link == phone {
                    Phone {
                        watching: Some(pane),
                        ..each
                    }
                } else {
                    each
                }
            };
            let phones = state.phones.into_iter().map(watch).collect();
            let next = State { phones, ..state };
            let whole = next
                .pane(pane)
                .map(|found| Send::Phone(phone, Note::Chat(pane, found.whole())));
            let sends = whole.into_iter().collect();
            (next, sends)
        }
        Event::Typed { phone, pane, typed } => {
            let order = match typed {
                Typed::Say(say) => Order::Say(say),
                Typed::Retry(say) => Order::Retry(say),
                Typed::Forget(say) => Order::Forget(say),
                Typed::Stop(talk, turn) => Order::Stop(talk, turn),
            };
            let sends = match (state.grant(phone), state.pane(pane)) {
                (Grant::Type | Grant::Allow, Some(found)) => vec![Send::Plugin(found.link, order)],
                (Grant::Read, _) | (_, None) => Vec::new(),
            };
            (state, sends)
        }
        Event::Answered {
            phone,
            pane,
            ask,
            choice,
            body,
        } => {
            let asked = state
                .pane(pane)
                .and_then(|found| found.asks.iter().find(|each| each.id == ask));
            let passage = asked.map_or(Passage::Held, |found| {
                gate(state.grant(phone), found.kind, choice)
            });
            let sends = match passage {
                Passage::Through => vec![Send::Plugin(pane, Order::Answer(body))],
                Passage::Held => Vec::new(),
            };
            (state, sends)
        }
    }
}
