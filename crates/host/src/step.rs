//! サーバーの遷移。プラグインと iPhone から来たことを受けて、次の状態と、送るものを返す。
//! 決まりは `Proofs/Host.lean` で証明する。

use crate::prim::{Bytes, CallId, Count, Json, Link, Size, TurnNumber, Word};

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
    /// プラグインがつないだ。端末の中で動いていれば、その名前も言う。
    PluginJoined(Link, Word, Option<Word>),
    /// プラグインが、会話の印を言った。再起動の後に、同じ会話で開き直すために覚える。
    Resumable(Link, Word),
    PluginLeft(Link),
    /// 端末の預かり役と、つながった。
    ScreenJoined {
        pane: Link,
        /// 端末の名前。預かり役の口の名前と同じ。
        id: Word,
        name: Word,
        folder: Word,
        size: Size,
    },
    ScreenLeft(Link),
    Printed(Link, Bytes),
    Resized(Link, Size),
    /// iPhone が、端末に打った。
    Keyed {
        phone: Link,
        pane: Link,
        bytes: Bytes,
    },
    /// PC のアプリが、並びを言った。どの端末が、どの Space のどのタブにあるか。
    Laid {
        from: Link,
        places: Vec<Place>,
    },
    /// iPhone が、端末を閉じた。
    Shut {
        phone: Link,
        pane: Link,
    },
    /// iPhone が、新しい端末を頼んだ。`near` は、今見ているペイン。
    Wanted {
        phone: Link,
        near: Option<Link>,
        reach: Reach,
    },
    Told(Link, News),
    Chatted(Link, Message),
    Asked(Link, Option<CallId>, Vec<Ask>),
    Measured(Json),
    /// Mac の CPU とメモリ。
    Felt(Json),
    PhoneJoined(Link, Grant),
    /// PC のアプリがつないだ。見るだけで、通知を止めない。
    DeskJoined(Link),
    /// herdr の道具が、互換の口で、生きているかを聞いた。頼みの番号を、そのまま返す。
    GuestPinged(Link, Json),
    /// herdr の道具が、互換の口で頼んだ。並びを知っているのは PC のアプリなので、そこへ回す。
    GuestAsked {
        guest: Link,
        id: Json,
        request: Json,
    },
    GuestLeft(Link),
    /// 回した頼みに、答えが来た。
    Replied {
        from: Link,
        guest: Link,
        line: Json,
    },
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

/// PC のアプリでの、端末の置き場。
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Place {
    /// 端末の名前。
    pub pane: Word,
    pub space: Word,
    pub tab: Word,
}

/// 新しい端末を、どこに開くか。
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Reach {
    Tab,
    Space,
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
    /// この `claude` が中で動いている、端末の名前。
    pub inside: Option<Word>,
}

/// 一覧に出す端末。
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ScreenRow {
    pub pane: Link,
    /// 端末の名前。中で動く `claude` の行の `inside` と、同じ字。
    pub id: Word,
    pub name: Word,
    pub folder: Word,
    pub size: Size,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Note {
    Hello(Grant),
    /// 3 つ目は、PC のアプリでの置き場。分かっているペインだけ。
    Panes(Vec<Row>, Vec<ScreenRow>, Vec<(Link, Place)>),
    /// 端末を見始めた。これまでの出力を、流し直す。
    Screen(Link, Size, Vec<Bytes>),
    Output(Link, Bytes),
    Sized(Link, Size),
    Chat(Link, Message),
    Usage(Json),
    Vitals(Json),
    /// つながっている iPhone の数。
    Phones(Count),
    /// herdr の道具の頼み。PC のアプリが答える。
    Asked(Link, Json),
    /// iPhone が、新しい端末を頼んだ。並びを持つ PC のアプリが開く。そばのペインの名前も言う。
    Open(Reach, Option<Word>),
}

/// 互換の口への答え。
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Reply {
    Pong(Json),
    /// PC のアプリの答えを、そのまま。
    Line(Json),
    /// PC のアプリが開いていない。
    NoDesk(Json),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Send {
    Plugin(Link, Order),
    Phone(Link, Note),
    /// 離れている iPhone に、待っていると知らせる。会話の文は入れない。
    Notify(Waiting, Word),
    /// 預かり役に、中で動いている `claude` の会話の印を教える。`None` は、終わった。
    Keeper(Link, Option<Word>),
    /// 端末に打つ。
    Screen(Link, Bytes),
    /// 端末を閉じる。中のプログラムも終わる。
    Shut(Link),
    /// PC のアプリがない時に、端末を 1 枚始める。そばの端末の名前が分かれば、同じフォルダで。
    Spawn(Option<Word>),
    /// 互換の口に答えて、閉じる。
    Guest(Link, Reply),
}

/// `claude` が、どの端末の中で動いているか。
#[derive(Clone, Debug)]
enum Nest {
    Loose,
    In(Word),
    /// 会話の印も分かっている。
    Resumable(Word, Word),
}

#[derive(Clone, Debug)]
struct Pane {
    link: Link,
    folder: Word,
    nest: Nest,
    doing: Doing,
    ended: Ended,
    asks: Vec<Ask>,
    items: Vec<Json>,
    tail: Option<Tail>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Seat {
    Phone,
    Desk,
}

#[derive(Clone, Copy, Debug)]
struct Phone {
    link: Link,
    seat: Seat,
    grant: Grant,
    watching: Option<Link>,
}

#[derive(Clone, Debug)]
struct Screen {
    row: ScreenRow,
    id: Word,
    past: Vec<Bytes>,
}

#[derive(Clone, Debug, Default)]
pub struct State {
    panes: Vec<Pane>,
    screens: Vec<Screen>,
    phones: Vec<Phone>,
    usage: Option<Json>,
    vitals: Option<Json>,
    /// 答えを待っている、herdr の道具と、その頼みの番号。
    guests: Vec<(Link, Json)>,
    /// PC のアプリが言った並び。アプリを閉じた後も、覚えておく。
    layout: Vec<Place>,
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
            inside: self.inside().cloned(),
        }
    }

    fn inside(&self) -> Option<&Word> {
        match &self.nest {
            Nest::Loose => None,
            Nest::In(screen) | Nest::Resumable(screen, _) => Some(screen),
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
        self.to_all(&self.list())
    }

    /// つながっている iPhone の数。PC のアプリは数えない。
    /// つないでいる PC のアプリ。
    fn desk(&self) -> Option<Link> {
        let mut desks = self.phones.iter().filter(|phone| phone.seat == Seat::Desk);
        desks.next().map(|phone| phone.link)
    }

    fn count(&self) -> Count {
        Count::of(self.phones.iter().filter(|phone| phone.seat == Seat::Phone))
    }

    fn counted(&self) -> Vec<Send> {
        self.to_all(&Note::Phones(self.count()))
    }

    /// 会話の印を、その `claude` が動いている端末の預かり役に教える。
    fn remind(&self) -> Vec<Send> {
        let known = self.panes.iter().filter_map(|pane| match &pane.nest {
            Nest::Resumable(screen, session) => Some((screen, session)),
            Nest::Loose | Nest::In(_) => None,
        });
        known
            .filter_map(|(id, session)| {
                let screen = self.screens.iter().find(|screen| screen.id == *id)?;
                Some(Send::Keeper(screen.row.pane, Some(session.clone())))
            })
            .collect()
    }

    fn list(&self) -> Note {
        let screens = self.screens.iter().map(|screen| screen.row.clone());
        let at = |name: &Word| self.layout.iter().find(|place| place.pane == *name);
        let terms = self
            .screens
            .iter()
            .filter_map(|screen| Some((screen.row.pane, at(&screen.id)?.clone())));
        // 端末の中の `claude` は、その端末と同じ所に出す
        let agents = self.panes.iter().filter_map(|pane| match &pane.nest {
            Nest::In(name) | Nest::Resumable(name, _) => Some((pane.link, at(name)?.clone())),
            Nest::Loose => None,
        });
        Note::Panes(
            self.rows(),
            screens.collect(),
            terms.chain(agents).collect(),
        )
    }

    fn screen(&self, link: Link) -> Option<&Screen> {
        self.screens.iter().find(|screen| screen.row.pane == link)
    }

    fn watchers(&self, pane: Link, note: &Note) -> Vec<Send> {
        let watching = self
            .phones
            .iter()
            .filter(|phone| phone.watching == Some(pane));
        watching
            .map(|phone| Send::Phone(phone.link, note.clone()))
            .collect()
    }

    fn redraw(self, link: Link, turn: impl Fn(Screen) -> Screen) -> State {
        let redrawn = |screen: Screen| {
            if screen.row.pane == link {
                turn(screen)
            } else {
                screen
            }
        };
        let screens = self.screens.into_iter().map(redrawn).collect();
        State { screens, ..self }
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

/// つながっている iPhone が、あるか。
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Audience {
    Away,
    Present,
}

/// 人の、どの答えを待っているか。
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Waiting {
    Permit,
    Question,
    Plan,
    /// 回が終わり、次の文を待っている。
    Reply,
}

/// Mac の前に、人がいるか。
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Chair {
    Taken,
    Empty,
}

/// Mac を最後に触ってから、この長さより短ければ、前に人がいると見る。
const AT_DESK: std::time::Duration = std::time::Duration::from_secs(120);

/// 証明：Host.chair_taken_when_recent
#[must_use]
pub fn chair(idle: std::time::Duration) -> Chair {
    if idle < AT_DESK {
        Chair::Taken
    } else {
        Chair::Empty
    }
}

/// 待ちを、本当に知らせるか。回が終わった知らせは、Mac の前に人がいれば要らない。
/// 許可・質問・計画は、いつも知らせる。
///
/// 証明：Host.asks_always_told、Host.reply_only_when_empty
#[must_use]
pub fn told(waiting: Waiting, chair: Chair) -> Passage {
    match (waiting, chair) {
        (Waiting::Reply, Chair::Taken) => Passage::Held,
        (Waiting::Reply, Chair::Empty)
        | (Waiting::Permit | Waiting::Question | Waiting::Plan, _) => Passage::Through,
    }
}

/// 通知を送るか。待ち始めた時に、iPhone が離れていれば送る。
///
/// 証明：Host.notice_only_when_waiting、Host.quiet_when_present、Host.no_repeat
#[must_use]
pub fn notice(before: Status, after: Status, audience: Audience) -> Option<Waiting> {
    let waiting = match after {
        Status::Approval => Some(Waiting::Permit),
        Status::Question => Some(Waiting::Question),
        Status::Plan => Some(Waiting::Plan),
        Status::Done => Some(Waiting::Reply),
        Status::Working | Status::Stopped | Status::Failed | Status::Idle => None,
    };
    match audience {
        Audience::Away => waiting.filter(|_| before != after),
        Audience::Present => None,
    }
}

/// 端末に打ってよいか。見るだけの iPhone は、打てない。
///
/// herdr の道具への答えを、通すか。答えてよいのは、PC のアプリだけ。
///
/// 証明：Host.only_desk_replies
#[must_use]
pub fn relay(seat: Seat) -> Passage {
    match seat {
        Seat::Desk => Passage::Through,
        Seat::Phone => Passage::Held,
    }
}

/// 証明：Host.reader_keys_nothing
#[must_use]
pub fn keys(grant: Grant) -> Passage {
    match grant {
        Grant::Type | Grant::Allow => Passage::Through,
        Grant::Read => Passage::Held,
    }
}

/// 証明：Host.allows_only_granted、Host.reader_sends_nothing、Host.reader_keys_nothing、Host.quiet_when_present
#[must_use]
pub fn step(state: State, event: Event) -> (State, Vec<Send>) {
    let before: Vec<(Link, Status)> = state
        .panes
        .iter()
        .map(|pane| (pane.link, pane.status()))
        .collect();
    let (next, sends) = moved(state, event);
    let audience = if next.count().number() == 0 {
        Audience::Away
    } else {
        Audience::Present
    };
    let notices = next.panes.iter().filter_map(|pane| {
        let was = before.iter().find(|(link, _)| *link == pane.link);
        let was = was.map_or(Status::Idle, |(_, status)| *status);
        notice(was, pane.status(), audience)
            .map(|waiting| Send::Notify(waiting, pane.folder.clone()))
    });
    let all = sends
        .into_iter()
        .chain(notices.collect::<Vec<_>>())
        .collect();
    (next, all)
}

/// iPhone か PC のアプリが、つないだ。今の様子を、ひととおり送る。
fn seated(state: State, link: Link, seat: Seat, grant: Grant) -> (State, Vec<Send>) {
    let phone = Phone {
        link,
        seat,
        grant,
        watching: None,
    };
    let others = state.phones.into_iter().filter(|old| old.link != link);
    let phones = others.chain([phone]).collect();
    let next = State { phones, ..state };
    let usage = next.usage.clone().map(Note::Usage);
    let vitals = next.vitals.clone().map(Note::Vitals);
    let known = usage.into_iter().chain(vitals);
    let notes = [Note::Hello(grant), next.list()].into_iter().chain(known);
    let hello = notes.map(|note| Send::Phone(link, note));
    let sends = hello.chain(next.counted()).collect();
    (next, sends)
}

fn moved(state: State, event: Event) -> (State, Vec<Send>) {
    match event {
        Event::Resumable(link, session) => {
            let next = state.change(link, |pane| {
                let nest = match pane.nest {
                    Nest::Loose => Nest::Loose,
                    Nest::In(screen) | Nest::Resumable(screen, _) => {
                        Nest::Resumable(screen, session.clone())
                    }
                };
                Pane { nest, ..pane }
            });
            let sends = next.remind();
            (next, sends)
        }
        Event::PluginJoined(link, folder, inside) => {
            let pane = Pane {
                link,
                folder,
                nest: inside.map_or(Nest::Loose, Nest::In),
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
            let gone = state.pane(link).and_then(Pane::inside).cloned();
            let host = gone.and_then(|id| state.screens.iter().find(|screen| screen.id == id));
            let forget = host.map(|screen| Send::Keeper(screen.row.pane, None));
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
            let sends = next.rows_to_all().into_iter().chain(forget).collect();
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
        Event::ScreenJoined {
            pane,
            id,
            name,
            folder,
            size,
        } => {
            let row = ScreenRow {
                pane,
                id: id.clone(),
                name,
                folder,
                size,
            };
            let joined = Screen {
                row,
                id,
                past: Vec::new(),
            };
            let others = state.screens.into_iter().filter(|old| old.row.pane != pane);
            let screens = others.chain([joined]).collect();
            let next = State { screens, ..state };
            let sends = next
                .rows_to_all()
                .into_iter()
                .chain(next.remind())
                .collect();
            (next, sends)
        }
        Event::ScreenLeft(pane) => {
            let screens = state.screens.into_iter().filter(|old| old.row.pane != pane);
            let next = State {
                screens: screens.collect(),
                ..state
            };
            let sends = next.rows_to_all();
            (next, sends)
        }
        Event::Printed(pane, bytes) => {
            let sends = state.watchers(pane, &Note::Output(pane, bytes.clone()));
            let next = state.redraw(pane, |screen| {
                let past = screen.past.into_iter().chain([bytes.clone()]).collect();
                Screen {
                    past: Bytes::keep_last(past),
                    ..screen
                }
            });
            (next, sends)
        }
        Event::Resized(pane, size) => {
            let next = state.redraw(pane, |screen| Screen {
                row: ScreenRow { size, ..screen.row },
                ..screen
            });
            let sized = next.watchers(pane, &Note::Sized(pane, size));
            let sends = sized.into_iter().chain(next.rows_to_all()).collect();
            (next, sends)
        }
        Event::Keyed { phone, pane, bytes } => {
            let sends = match (keys(state.grant(phone)), state.screen(pane)) {
                (Passage::Through, Some(_)) => vec![Send::Screen(pane, bytes)],
                (Passage::Held, _) | (_, None) => Vec::new(),
            };
            (state, sends)
        }
        Event::Laid { from, places } => {
            let seat = state.phones.iter().find(|phone| phone.link == from);
            match seat.map_or(Passage::Held, |phone| relay(phone.seat)) {
                Passage::Through => {
                    let next = State {
                        layout: places,
                        ..state
                    };
                    let sends = next.rows_to_all();
                    (next, sends)
                }
                Passage::Held => (state, Vec::new()),
            }
        }
        Event::Shut { phone, pane } => {
            let sends = match (keys(state.grant(phone)), state.screen(pane)) {
                (Passage::Through, Some(_)) => vec![Send::Shut(pane)],
                (Passage::Held, _) | (_, None) => Vec::new(),
            };
            (state, sends)
        }
        Event::Wanted { phone, near, reach } => {
            let screen = near.and_then(|near| state.screen(near));
            let sends = match (keys(state.grant(phone)), state.desk()) {
                (Passage::Held, _) => Vec::new(),
                (Passage::Through, Some(desk)) => {
                    let name = screen.map(|screen| screen.id.clone());
                    vec![Send::Phone(desk, Note::Open(reach, name))]
                }
                (Passage::Through, None) => {
                    vec![Send::Spawn(screen.map(|screen| screen.id.clone()))]
                }
            };
            (state, sends)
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
        Event::DeskJoined(link) => seated(state, link, Seat::Desk, Grant::Read),
        Event::PhoneJoined(link, grant) => seated(state, link, Seat::Phone, grant),
        Event::PhoneLeft(link) => {
            let phones = state
                .phones
                .into_iter()
                .filter(|phone| phone.link != link)
                .collect();
            let next = State { phones, ..state };
            // 答える相手がいなくなったら、待たせない
            if next.desk().is_some() {
                let sends = next.counted();
                return (next, sends);
            }
            let refused = next.guests.iter().cloned();
            let refused = refused.map(|(guest, id)| Send::Guest(guest, Reply::NoDesk(id)));
            let sends = refused.chain(next.counted()).collect();
            (
                State {
                    guests: Vec::new(),
                    ..next
                },
                sends,
            )
        }
        Event::GuestPinged(guest, id) => (state, vec![Send::Guest(guest, Reply::Pong(id))]),
        Event::GuestAsked { guest, id, request } => match state.desk() {
            Some(desk) => {
                let waiting = [(guest, id)];
                let guests = state.guests.iter().cloned().chain(waiting).collect();
                let sends = vec![Send::Phone(desk, Note::Asked(guest, request))];
                (State { guests, ..state }, sends)
            }
            None => (state, vec![Send::Guest(guest, Reply::NoDesk(id))]),
        },
        Event::GuestLeft(guest) => {
            let guests = state.guests.into_iter();
            let guests = guests.filter(|(each, _)| *each != guest).collect();
            (State { guests, ..state }, Vec::new())
        }
        Event::Replied { from, guest, line } => {
            let seat = state.phones.iter().find(|phone| phone.link == from);
            let passage = seat.map_or(Passage::Held, |phone| relay(phone.seat));
            let is_waiting = state.guests.iter().any(|(each, _)| *each == guest);
            match (passage, is_waiting) {
                (Passage::Through, true) => {
                    let guests = state.guests.into_iter();
                    let guests = guests.filter(|(each, _)| *each != guest).collect();
                    let sends = vec![Send::Guest(guest, Reply::Line(line))];
                    (State { guests, ..state }, sends)
                }
                (Passage::Through | Passage::Held, _) => (state, Vec::new()),
            }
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
            let whole = next.pane(pane).map(|found| Note::Chat(pane, found.whole()));
            let drawn = next
                .screen(pane)
                .map(|found| Note::Screen(pane, found.row.size, found.past.clone()));
            let notes = whole.into_iter().chain(drawn);
            let sends = notes.map(|note| Send::Phone(phone, note)).collect();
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
