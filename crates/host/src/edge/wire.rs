//! 行の JSON と、型の付いた出来事の間を訳す。
#![allow(clippy::disallowed_types)]

use base64::Engine;
use base64::engine::general_purpose::STANDARD;
use serde_json::{Value, json};

use crate::prim::{Bytes, CallId, Json, Link, Size, TurnNumber, Word};
use crate::step::Place;
use crate::step::{
    Ask, AskKind, Choice, Doing, Ended, Event, Grant, Message, News, Note, Order, Reach, Reply,
    Row, ScreenRow, Status, Tail, Typed, Whole,
};

/// herdr の道具と話す形の版。違うと、本物の `herdr` の命令は、頼む前にあきらめる。
const HERDR_PROTOCOL: u32 = 22;

const ASKING: [&str; 2] = ["permission prompt", "input needed"];

/// base64 の字を、バイト列に。
pub fn bytes_of(value: &Value) -> Option<Bytes> {
    Bytes::new(STANDARD.decode(value.as_str()?).ok()?)
}

pub fn packed(raw: &[u8]) -> String {
    STANDARD.encode(raw)
}

/// `[桁, 行]`。
pub fn size_of(value: &Value) -> Option<Size> {
    let cols = u16::try_from(value.get(0)?.as_u64()?).ok()?;
    let rows = u16::try_from(value.get(1)?.as_u64()?).ok()?;
    Size::new(cols, rows)
}

pub fn size_json(size: Size) -> Value {
    json!([size.cols(), size.rows()])
}

fn word(value: &Value, key: &str) -> Option<Word> {
    Word::new(value.get(key)?.as_str()?)
}

fn doing(value: &Value) -> Doing {
    let waits = value.get("waitingFor").and_then(Value::as_str);
    match value.get("status").and_then(Value::as_str) {
        Some("busy") => Doing::Busy,
        // 設定の画面を開いただけの時も「待っている」になる
        Some("waiting") if waits.is_some_and(|what| ASKING.contains(&what)) => Doing::Waiting,
        _ => Doing::Idle,
    }
}

fn ended(value: &Value) -> Ended {
    match value.get("reason").and_then(Value::as_str) {
        None => Ended::Never,
        Some("answer") => Ended::Done,
        Some("aborted") => Ended::Stopped,
        Some(_) => Ended::Failed,
    }
}

fn news(args: &Value) -> Option<News> {
    match args.get("type")?.as_str()? {
        "hello" => {
            let state = args.get("state")?;
            let is_running = args.get("isRunning").and_then(Value::as_bool) == Some(true);
            let now = if is_running {
                Doing::Busy
            } else {
                doing(state)
            };
            Some(News::Hello(
                now,
                args.get("last").map_or(Ended::Never, ended),
            ))
        }
        "state" => Some(News::Now(doing(args))),
        "turn" => Some(News::Began),
        "end" => Some(News::Ended(ended(args))),
        "switch" => Some(News::Switched),
        _ => None,
    }
}

fn message(args: &Value) -> Option<Message> {
    let is_first = args.get("part")?.as_u64()? == 0 && args.get("isWhole")?.as_bool()?;
    let whole = if is_first { Whole::Fresh } else { Whole::More };
    let items = args
        .get("items")?
        .as_array()?
        .iter()
        .map(Json::of)
        .collect();
    let tail = if args.get("isLast")?.as_bool()? {
        let turn = args
            .get("turn")
            .and_then(Value::as_u64)
            .and_then(TurnNumber::new);
        Some(Tail {
            live: Json::of(args.get("live")?),
            talk: word(args, "talk")?,
            turn,
        })
    } else {
        None
    };
    Some(Message { whole, items, tail })
}

fn ask(value: &Value) -> Option<Ask> {
    let kind = match value.get("kind")?.as_str()? {
        "permit" => AskKind::Permit,
        "question" => AskKind::Question,
        "plan" => AskKind::Plan,
        _ => return None,
    };
    Some(Ask {
        id: word(value, "id")?,
        kind,
        body: Json::of(value),
    })
}

/// プラグインから来た 1 行。読めない行は捨てる。
pub fn from_plugin(link: Link, line: &str) -> Option<Event> {
    let value: Value = serde_json::from_str(line).ok()?;
    if let Some(hello) = value.get("hello") {
        let name = hello
            .get("folder")
            .and_then(Value::as_str)
            .unwrap_or("claude");
        let inside = hello
            .get("pane")
            .and_then(Value::as_str)
            .and_then(Word::new);
        return Some(Event::PluginJoined(
            link,
            Word::cut(name).or_else(|| Word::new("claude"))?,
            inside,
        ));
    }
    if value.get("desk").is_some() {
        return Some(Event::DeskJoined(link));
    }
    if let Some(screen) = value.get("screen") {
        let named = |key: &str| {
            let given = screen.get(key).and_then(Value::as_str).unwrap_or("shell");
            Word::cut(given).or_else(|| Word::new("shell"))
        };
        return Some(Event::ScreenJoined {
            pane: link,
            id: word(screen, "pane")?,
            name: named("name")?,
            folder: named("folder")?,
            size: size_of(screen.get("size")?)?,
        });
    }
    if let Some(out) = value.get("out") {
        return Some(Event::Printed(link, bytes_of(out)?));
    }
    if let Some(size) = value.get("size") {
        return Some(Event::Resized(link, size_of(size)?));
    }
    let args = value.get("args")?;
    match value.get("op")?.as_str()? {
        "agent.tell" => Some(Event::Told(link, news(args)?)),
        "agent.chat" => Some(Event::Chatted(link, message(args)?)),
        "agent.asks" => {
            let call = value
                .get("id")
                .and_then(Value::as_u64)
                .and_then(CallId::new);
            let asks = args
                .get("asks")?
                .as_array()?
                .iter()
                .filter_map(ask)
                .collect();
            Some(Event::Asked(link, call, asks))
        }
        "agent.usage" => Some(Event::Measured(Json::of(args))),
        _ => None,
    }
}

pub fn to_plugin(order: &Order) -> String {
    match order {
        Order::Welcome => {
            json!({"allow": true, "chat": true, "asks": true, "usage": true}).to_string()
        }
        Order::Heard(call) => json!({"id": call.number()}).to_string(),
        Order::Say(say) => format!("{{\"say\":{}}}", say.text()),
        Order::Retry(say) => format!("{{\"retry\":{}}}", say.text()),
        Order::Forget(say) => format!("{{\"forget\":{}}}", say.text()),
        Order::Stop(talk, turn) => {
            json!({"stop": {"talk": talk.text(), "turn": turn.number()}}).to_string()
        }
        Order::Answer(answer) => format!("{{\"answer\":{}}}", answer.text()),
    }
}

/// プラグインの挨拶に入っている、会話の印。
pub fn session_of(line: &str) -> Option<Word> {
    let value: Value = serde_json::from_str(line).ok()?;
    let args = value.get("args")?;
    let is_hello = args.get("type").and_then(Value::as_str) == Some("hello");
    is_hello.then(|| word(args, "session")).flatten()
}

pub fn to_keeper(session: Option<&Word>) -> String {
    json!({"claude": session.map(Word::text)}).to_string()
}

pub fn to_screen(bytes: &Bytes) -> String {
    json!({"in": packed(bytes.raw())}).to_string()
}

/// iPhone の最初の 1 行から、合言葉を取り出す。
pub fn token_of(line: &str) -> Option<String> {
    let value: Value = serde_json::from_str(line).ok()?;
    Some(value.get("hello")?.get("token")?.as_str()?.to_owned())
}

fn pane_of(value: &Value) -> Option<Link> {
    Link::new(value.get("pane")?.as_u64()?)
}

/// herdr の道具の 1 行。読めなければ、番号なしの頼みとして回さず、断る。
pub fn from_guest(guest: Link, line: &str) -> Event {
    let value: Value = serde_json::from_str(line).unwrap_or(Value::Null);
    let id = Json::of(value.get("id").unwrap_or(&Value::Null));
    if value.get("method").and_then(Value::as_str) == Some("ping") {
        return Event::GuestPinged(guest, id);
    }
    Event::GuestAsked {
        guest,
        id,
        request: Json::of(&value),
    }
}

pub fn to_guest(reply: &Reply) -> String {
    match reply {
        Reply::Pong(id) => format!(
            "{{\"id\":{},\"result\":{}}}",
            id.text(),
            json!({"type": "pong", "version": env!("CARGO_PKG_VERSION"), "protocol": HERDR_PROTOCOL})
        ),
        Reply::Line(line) => line.text().to_owned(),
        Reply::NoDesk(id) => format!(
            "{{\"id\":{},\"error\":{}}}",
            id.text(),
            json!({"code": "no_foreground_client", "message": "DivTerm Next のアプリが開いていません"})
        ),
    }
}

pub fn from_phone(phone: Link, line: &str) -> Option<Event> {
    let value: Value = serde_json::from_str(line).ok()?;
    if let Some(reply) = value.get("reply") {
        return Some(Event::Replied {
            from: phone,
            guest: reply
                .get("guest")
                .and_then(Value::as_u64)
                .and_then(Link::new)?,
            line: Json::of(reply.get("line")?),
        });
    }
    let typed = |pane: Link, typed: Typed| Event::Typed { phone, pane, typed };
    if let Some(pane) = value
        .get("watch")
        .and_then(Value::as_u64)
        .and_then(Link::new)
    {
        return Some(Event::Watched { phone, pane });
    }
    if let Some(say) = value.get("say") {
        return Some(typed(pane_of(say)?, Typed::Say(Json::of(say.get("say")?))));
    }
    if let Some(say) = value.get("retry") {
        return Some(typed(
            pane_of(say)?,
            Typed::Retry(Json::of(say.get("retry")?)),
        ));
    }
    if let Some(say) = value.get("forget") {
        return Some(typed(
            pane_of(say)?,
            Typed::Forget(Json::of(say.get("forget")?)),
        ));
    }
    if let Some(stop) = value.get("stop") {
        let turn = TurnNumber::new(stop.get("turn")?.as_u64()?)?;
        return Some(typed(
            pane_of(stop)?,
            Typed::Stop(word(stop, "talk")?, turn),
        ));
    }
    if let Some(layout) = value.get("layout").and_then(Value::as_array) {
        let places = layout.iter().filter_map(|place| {
            Some(Place {
                pane: word(place, "pane")?,
                space: Word::cut(place.get("space")?.as_str()?)?,
                tab: Word::cut(place.get("tab")?.as_str()?)?,
            })
        });
        return Some(Event::Laid {
            from: phone,
            places: places.collect(),
        });
    }
    if let Some(pane) = value.get("close").and_then(Value::as_u64) {
        return Some(Event::Shut {
            phone,
            pane: Link::new(pane)?,
        });
    }
    if let Some(open) = value.get("open") {
        let is_space = open.get("reach").and_then(Value::as_str) == Some("space");
        return Some(Event::Wanted {
            phone,
            near: open.get("near").and_then(Value::as_u64).and_then(Link::new),
            reach: if is_space { Reach::Space } else { Reach::Tab },
        });
    }
    if let Some(key) = value.get("key") {
        return Some(Event::Keyed {
            phone,
            pane: pane_of(key)?,
            bytes: bytes_of(key.get("data")?)?,
        });
    }
    let answer = value.get("answer")?;
    let body = answer.get("answer")?;
    let is_allowed = body.get("allow").and_then(Value::as_bool) != Some(false);
    let choice = if is_allowed {
        Choice::Allow
    } else {
        Choice::Deny
    };
    Some(Event::Answered {
        phone,
        pane: pane_of(answer)?,
        ask: word(body, "id")?,
        choice,
        body: Json::of(body),
    })
}

pub fn grant_word(grant: Grant) -> &'static str {
    match grant {
        Grant::Read => "read",
        Grant::Type => "type",
        Grant::Allow => "allow",
    }
}

pub fn grant_of(raw: &str) -> Option<Grant> {
    [Grant::Read, Grant::Type, Grant::Allow]
        .into_iter()
        .find(|grant| grant_word(*grant) == raw)
}

fn status_word(status: Status) -> &'static str {
    match status {
        Status::Working => "working",
        Status::Approval => "approval",
        Status::Question => "question",
        Status::Plan => "plan",
        Status::Done => "done",
        Status::Stopped => "stopped",
        Status::Failed => "failed",
        Status::Idle => "idle",
    }
}

fn list(items: impl Iterator<Item = String>) -> String {
    format!("[{}]", items.collect::<Vec<_>>().join(","))
}

fn row(row: &Row, place: Option<&Place>) -> String {
    // PC のアプリの並びが分かれば、その Space とタブ。なければ、種類とフォルダで分ける
    let space = place.map_or("claude", |place| place.space.text());
    let tab = place.map_or(row.folder.text(), |place| place.tab.text());
    let asks = list(row.asks.iter().map(|ask| ask.body.text().to_owned()));
    let inside = row.inside.as_ref().map(Word::text);
    let head = json!({"inside": inside, "id": row.pane.number(), "space": space, "tab": tab, "label": "Claude", "kind": "agent", "status": status_word(row.status)});
    let head = head.to_string();
    format!("{},\"asks\":{asks}}}", head.trim_end_matches('}'))
}

fn screen_row(row: &ScreenRow, place: Option<&Place>) -> String {
    let space = place.map_or("shell", |place| place.space.text());
    let tab = place.map_or(row.folder.text(), |place| place.tab.text());
    json!({"name": row.id.text(), "id": row.pane.number(), "space": space, "tab": tab, "label": row.name.text(), "kind": "term", "status": "idle", "asks": [], "size": size_json(row.size)}).to_string()
}

fn chat(pane: Link, message: &Message) -> String {
    let items = list(message.items.iter().map(|item| item.text().to_owned()));
    let tail = message.tail.as_ref().map_or("null".to_owned(), |tail| {
        let turn = tail.turn.map_or(Value::Null, |turn| json!(turn.number()));
        format!(
            "{{\"live\":{},\"talk\":{},\"turn\":{turn}}}",
            tail.live.text(),
            tail.talk.quoted().text()
        )
    });
    let is_whole = message.whole == Whole::Fresh;
    format!(
        "{{\"chat\":{{\"pane\":{},\"whole\":{is_whole},\"items\":{items},\"tail\":{tail}}}}}",
        pane.number()
    )
}

/// 預かり役に、端末を閉じるよう頼む 1 行。
pub fn to_shut() -> String {
    json!({"close": true}).to_string()
}

pub fn to_phone(note: &Note) -> String {
    match note {
        Note::Asked(guest, request) => format!(
            "{{\"ask\":{{\"guest\":{},\"request\":{}}}}}",
            guest.number(),
            request.text()
        ),
        Note::Hello(grant) => {
            // `tools`：herdr の道具の頼みを、PC のアプリへ回せる版
            json!({"hello": {"grant": grant_word(*grant), "form": 1, "tools": 1}}).to_string()
        }
        Note::Panes(rows, screens, places) => {
            let at = |pane: Link| {
                let found = places.iter().find(|(each, _)| *each == pane);
                found.map(|(_, place)| place)
            };
            let rows = rows.iter().map(|each| row(each, at(each.pane)));
            let screens = screens.iter().map(|each| screen_row(each, at(each.pane)));
            let all = rows.chain(screens);
            format!("{{\"panes\":{}}}", list(all))
        }
        Note::Screen(pane, size, past) => {
            let all: Vec<u8> = past
                .iter()
                .flat_map(|bytes| bytes.raw().iter().copied())
                .collect();
            json!({"screen": {"pane": pane.number(), "size": size_json(*size), "data": packed(&all)}}).to_string()
        }
        Note::Output(pane, bytes) => {
            json!({"out": {"pane": pane.number(), "data": packed(bytes.raw())}}).to_string()
        }
        Note::Sized(pane, size) => {
            json!({"size": {"pane": pane.number(), "size": size_json(*size)}}).to_string()
        }
        Note::Chat(pane, message) => chat(*pane, message),
        Note::Usage(usage) => format!("{{\"usage\":{}}}", usage.text()),
        Note::Vitals(vitals) => format!("{{\"host\":{}}}", vitals.text()),
        Note::Phones(count) => json!({"phones": count.number()}).to_string(),
        Note::Open(reach, near) => {
            let reach = match reach {
                Reach::Tab => "tab",
                Reach::Space => "space",
            };
            json!({"open": {"reach": reach, "near": near.as_ref().map(Word::text)}}).to_string()
        }
    }
}
