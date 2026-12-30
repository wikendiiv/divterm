//! つながりと糸。来たものを順に `step` へ渡し、返ってきたものを送る。
#![allow(clippy::disallowed_types)]

use std::collections::HashMap;
use std::io::{self, BufRead, BufReader, Read, Write};
use std::net::{IpAddr, Ipv4Addr, Shutdown, TcpListener, TcpStream};
use std::os::unix::net::{UnixListener, UnixStream};
use std::os::unix::process::CommandExt;
use std::process::{Command, ExitCode, Stdio};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::mpsc::{Sender, channel};
use std::thread;
use std::time::Duration;

use super::{bark, herdr, keep, manifest, pair, place, table, view, vitals, wire};
use crate::prim::{Link, Word};
use crate::step::{Event, Grant, Send, State, step};

const PORT: u16 = 47160;
/// プラグインの 1 行は 300 KB まで。
const LONGEST_LINE: u64 = 4 << 20;
const WRITE_WAIT: Duration = Duration::from_secs(5);
const GUEST_WAIT: Duration = Duration::from_secs(15);
const START_WAIT: Duration = Duration::from_millis(100);
const START_TRIES: u32 = 50;
const TAILSCALE: [&str; 2] = [
    "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
    "tailscale",
];

static LINKS: AtomicU64 = AtomicU64::new(1);

enum Wire {
    Unix(UnixStream),
    Tcp(TcpStream),
}

#[derive(Clone, Copy, PartialEq)]
enum Role {
    Plugin,
    Stranger,
    Phone,
    /// herdr の道具。1 つ頼んで、答えを受けたら終わる。
    Guest,
}

enum Came {
    Opened(Link, Role, Wire),
    Line(Link, String),
    Closed(Link),
    Felt(crate::prim::Json),
}

impl Wire {
    fn send(&mut self, line: &str) -> io::Result<()> {
        let bytes = format!("{line}\n");
        match self {
            Wire::Unix(stream) => stream.write_all(bytes.as_bytes()),
            Wire::Tcp(stream) => stream.write_all(bytes.as_bytes()),
        }
    }

    fn close(&self) {
        let _ = match self {
            Wire::Unix(stream) => stream.shutdown(Shutdown::Both),
            Wire::Tcp(stream) => stream.shutdown(Shutdown::Both),
        };
    }
}

fn read_lines(link: Link, stream: impl Read, came: &Sender<Came>) {
    let mut reader = BufReader::new(stream);
    loop {
        let mut line = String::new();
        let read = (&mut reader).take(LONGEST_LINE).read_line(&mut line);
        // 長すぎる行は、終わりの改行がない
        if !read.is_ok_and(|count| count > 0) || !line.ends_with('\n') {
            break;
        }
        if came.send(Came::Line(link, line)).is_err() {
            return;
        }
    }
    let _ = came.send(Came::Closed(link));
}

fn opened(
    came: &Sender<Came>,
    role: Role,
    wire: Wire,
    reader: impl Read + std::marker::Send + 'static,
) {
    let Some(link) = Link::new(LINKS.fetch_add(1, Ordering::Relaxed)) else {
        return;
    };
    if came.send(Came::Opened(link, role, wire)).is_ok() {
        let came = came.clone();
        thread::spawn(move || read_lines(link, reader, &came));
    }
}

fn accept_plugins(listener: &UnixListener, came: &Sender<Came>) {
    for stream in listener.incoming().flatten() {
        let _ = stream.set_write_timeout(Some(WRITE_WAIT));
        if let Ok(reader) = stream.try_clone() {
            opened(came, Role::Plugin, Wire::Unix(stream), reader);
        }
    }
}

/// 改行を付けずに、送る側だけを閉じる相手もいる。
fn read_guest(link: Link, stream: UnixStream, came: &Sender<Came>) {
    let _ = stream.set_read_timeout(Some(GUEST_WAIT));
    let mut line = Vec::new();
    let _ = BufReader::new(stream)
        .take(LONGEST_LINE)
        .read_until(b'\n', &mut line);
    let line = String::from_utf8_lossy(&line).into_owned();
    if came.send(Came::Line(link, line)).is_ok() {
        // 答えが来なくても、いつまでも待たせない
        thread::sleep(GUEST_WAIT);
    }
    let _ = came.send(Came::Closed(link));
}

fn accept_guests(listener: &UnixListener, came: &Sender<Came>) {
    for stream in listener.incoming().flatten() {
        let _ = stream.set_write_timeout(Some(WRITE_WAIT));
        let Some(link) = Link::new(LINKS.fetch_add(1, Ordering::Relaxed)) else {
            continue;
        };
        let Ok(reader) = stream.try_clone() else {
            continue;
        };
        if came
            .send(Came::Opened(link, Role::Guest, Wire::Unix(stream)))
            .is_ok()
        {
            let came = came.clone();
            thread::spawn(move || read_guest(link, reader, &came));
        }
    }
}

/// 前の口に、名前を重ねる。消してから作ると、その間に来た本物の `herdr` が、相手がいないと思う。
fn open_door() -> io::Result<UnixListener> {
    let place = place::herdr_socket()?;
    let fresh = place.with_extension("new");
    let _ = std::fs::remove_file(&fresh);
    let door = UnixListener::bind(&fresh)?;
    std::fs::rename(&fresh, &place)?;
    Ok(door)
}

fn accept_phones(listener: &TcpListener, came: &Sender<Came>) {
    for stream in listener.incoming().flatten() {
        let _ = stream.set_write_timeout(Some(WRITE_WAIT));
        let _ = stream.set_nodelay(true);
        if let Ok(reader) = stream.try_clone() {
            opened(came, Role::Stranger, Wire::Tcp(stream), reader);
        }
    }
}

/// Tailscale の中の番地。外には口を開けない。
fn tailnet() -> Option<IpAddr> {
    TAILSCALE.iter().find_map(|program| {
        let said = Command::new(program)
            .args(["ip", "-4"])
            .stderr(Stdio::null())
            .output()
            .ok()?;
        String::from_utf8(said.stdout)
            .ok()?
            .lines()
            .next()?
            .trim()
            .parse()
            .ok()
    })
}

fn events(role: Role, link: Link, line: &str) -> (Role, Option<Event>) {
    match role {
        // PC のアプリは、こちら側の口から来て、iPhone と同じ知らせを受ける
        Role::Plugin => match wire::from_plugin(link, line) {
            Some(Event::DeskJoined(desk)) => (Role::Phone, Some(Event::DeskJoined(desk))),
            event => (role, event),
        },
        Role::Phone => (role, wire::from_phone(link, line)),
        Role::Guest => (role, Some(wire::from_guest(link, line))),
        Role::Stranger => match wire::token_of(line).and_then(|token| pair::grant_of(&token)) {
            Some(grant) => (Role::Phone, Some(Event::PhoneJoined(link, grant))),
            None => (role, None),
        },
    }
}

fn deliver(wires: &mut HashMap<Link, (Role, Wire)>, sends: Vec<Send>) {
    for send in sends {
        let (link, line) = match send {
            Send::Notify(waiting, folder) => {
                // 送るのに何秒かかかることがある
                thread::spawn(move || bark::notify(waiting, &folder));
                continue;
            }
            Send::Plugin(link, order) => (link, wire::to_plugin(&order)),
            Send::Phone(link, note) => (link, wire::to_phone(&note)),
            Send::Screen(link, bytes) => (link, wire::to_screen(&bytes)),
            Send::Shut(link) => (link, wire::to_shut()),
            Send::Spawn(folder) => {
                thread::spawn(move || {
                    if let Err(error) = view::fresh(folder.as_ref().map(Word::text)) {
                        eprintln!("divterm-next：端末を始められません：{error}");
                    }
                });
                continue;
            }
            Send::Keeper(link, session) => (link, wire::to_keeper(session.as_ref())),
            Send::Guest(link, reply) => {
                // 届いた分を残して閉じると、相手は、答えを読む前に「切れた」とだけ知る
                if let Some((_, Wire::Unix(stream))) = wires.get_mut(&link) {
                    let line = format!("{}\n", wire::to_guest(&reply));
                    let _ = stream.write_all(line.as_bytes());
                    let _ = stream.shutdown(Shutdown::Write);
                }
                continue;
            }
        };
        if let Some((_, wire)) = wires.get_mut(&link) {
            // 読む側が、切れたことに気づいて片付ける
            if wire.send(&line).is_err() {
                wire.close();
            }
        }
    }
}

fn serve() -> io::Result<()> {
    let socket = place::socket()?;
    if UnixStream::connect(&socket).is_ok() {
        return Ok(());
    }
    let _ = std::fs::remove_file(&socket);
    let plugins = UnixListener::bind(&socket)?;
    let home = tailnet().unwrap_or(IpAddr::V4(Ipv4Addr::LOCALHOST));
    // 試す時は、動いているサーバーと別の口にする
    let port = std::env::var("DIVTERM_NEXT_PORT")
        .ok()
        .and_then(|given| given.parse().ok())
        .unwrap_or(PORT);
    let phones = TcpListener::bind((home, port))?;
    std::fs::write(place::address()?, format!("{home}:{port}\n"))?;
    let (came, comes) = channel();
    let for_phones = came.clone();
    // 互換の口は、いつも開けておく。設定が切の時に断るのは、PC のアプリ
    if let Ok(door) = open_door() {
        let for_guests = came.clone();
        thread::spawn(move || accept_guests(&door, &for_guests));
    }
    thread::spawn(move || accept_plugins(&plugins, &came));
    let for_vitals = for_phones.clone();
    thread::spawn(move || accept_phones(&phones, &for_phones));
    thread::spawn(move || vitals::watch(|felt| for_vitals.send(Came::Felt(felt)).is_ok()));

    let mut wires: HashMap<Link, (Role, Wire)> = HashMap::new();
    let mut state = State::default();
    for came in comes {
        let events: Vec<Event> = match came {
            Came::Opened(link, role, wire) => {
                wires.insert(link, (role, wire));
                Vec::new()
            }
            Came::Line(link, line) => wires
                .get_mut(&link)
                .into_iter()
                .flat_map(|(role, wire)| {
                    let (now, event) = events(*role, link, line.trim_end());
                    // 合言葉の合わない相手とは、話さない
                    if now == Role::Stranger {
                        wire.close();
                    }
                    *role = now;
                    let session = match now {
                        Role::Plugin => wire::session_of(line.trim_end()),
                        Role::Phone | Role::Stranger | Role::Guest => None,
                    };
                    event
                        .into_iter()
                        .chain(session.map(|session| Event::Resumable(link, session)))
                })
                .collect(),
            // こちら側の口は、プラグインも端末の預かり役も使う
            Came::Closed(link) => match wires.remove(&link).map(|(role, _)| role) {
                Some(Role::Plugin) => vec![Event::PluginLeft(link), Event::ScreenLeft(link)],
                Some(Role::Phone) => vec![Event::PhoneLeft(link)],
                Some(Role::Guest) => vec![Event::GuestLeft(link)],
                Some(Role::Stranger) | None => Vec::new(),
            },
            Came::Felt(felt) => vec![Event::Felt(felt)],
        };
        for event in events {
            let (next, sends) = step(state, event);
            state = next;
            deliver(&mut wires, sends);
        }
    }
    Ok(())
}

/// サーバーが動いていなければ、端末を閉じても残る形で始める。
pub fn ensure_host() -> io::Result<()> {
    let socket = place::socket()?;
    if UnixStream::connect(&socket).is_ok() {
        return Ok(());
    }
    let mut host = Command::new(std::env::current_exe()?);
    host.arg("serve")
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .process_group(0);
    host.spawn()?;
    for _ in 0..START_TRIES {
        thread::sleep(START_WAIT);
        if UnixStream::connect(&socket).is_ok() {
            return Ok(());
        }
    }
    Err(io::Error::other("サーバーを始められません"))
}

fn claude(rest: &[String]) -> io::Result<()> {
    ensure_host()?;
    let plugin = place::lay_plugin()?;
    let failed = Command::new("claude")
        .args(rest)
        .env("CLAUDE_CODE_PLUGIN_DIRS", plugin)
        .env("DIVTERM_CLI", std::env::current_exe()?)
        .exec();
    Err(failed)
}

/// プラグインの子として動き、標準入出力をサーバーにつなぐ。
fn plugin() -> io::Result<()> {
    let mut stream = UnixStream::connect(place::socket()?)?;
    let folder = std::env::current_dir().ok();
    let name = folder
        .as_ref()
        .and_then(|path| path.file_name())
        .map(|name| name.to_string_lossy().into_owned());
    let pane = std::env::var("DIVTERM_NEXT_PANE").ok();
    let hello = serde_json::json!({"hello": {"folder": name, "pane": pane}});
    stream.write_all(format!("{hello}\n").as_bytes())?;
    let mut back = stream.try_clone()?;
    thread::spawn(move || {
        let _ = pour(&mut io::stdin().lock(), &mut stream);
        let _ = stream.shutdown(Shutdown::Both);
    });
    pour(&mut back, &mut io::stdout().lock())
}

/// `io::copy` は、行の途中でためることがある。
fn pour(from: &mut impl Read, to: &mut impl Write) -> io::Result<()> {
    let mut bytes = [0u8; 16 << 10];
    loop {
        let count = from.read(&mut bytes)?;
        let Some(read) = bytes.get(..count).filter(|read| !read.is_empty()) else {
            return Ok(());
        };
        to.write_all(read)?;
        to.flush()?;
    }
}

const HELP: &str = "使い方：
  divterm-next claude [claude の引数…]   iPhone から見える claude を始める
  divterm-next shell [命令…]              iPhone から見える端末を始める（閉じても中は続く）
  divterm-next list                      続いている端末を並べる
  divterm-next attach <名前>             続いている端末につなぐ
  divterm-next notify setup <Bark の鍵>   離れている iPhone に、待っていると知らせる（Bark）
  divterm-next notify test               試しに 1 通送る
  divterm-next notify off                知らせるのをやめる
  divterm-next pair [--can-allow|--read-only]   iPhone をつなぐ QR を出す
  divterm-next serve                     サーバーを前で動かす";

pub fn start() -> ExitCode {
    if herdr::is_called() {
        return ExitCode::from(herdr::main());
    }
    let words: Vec<String> = std::env::args().skip(1).collect();
    let (order, rest) = words
        .split_first()
        .map_or(("", &[][..]), |(order, rest)| (order.as_str(), rest));
    let done = match (order, rest.first().map(String::as_str)) {
        ("serve", None) => serve(),
        ("claude", _) => claude(rest),
        ("plugin", None) => plugin(),
        ("table", None) => {
            table::print();
            Ok(())
        }
        ("manifest", Some(folder)) => manifest::print(folder),
        ("notify", Some(_)) => bark::order(rest),
        ("shell", _) => view::shell(rest),
        ("spawn", Some(_)) => view::spawn(rest),
        ("list", None) => view::list(),
        ("attach", Some(name)) => view::attach(name),
        ("keep", Some(_)) => keep::keep(rest),
        ("pair", None) => ensure_host().and_then(|()| pair::show(Grant::Type)),
        ("pair", Some("--can-allow")) => ensure_host().and_then(|()| pair::show(Grant::Allow)),
        ("pair", Some("--read-only")) => ensure_host().and_then(|()| pair::show(Grant::Read)),
        _ => {
            println!("{HELP}");
            return ExitCode::from(2);
        }
    };
    match done {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("divterm-next：{error}");
            ExitCode::FAILURE
        }
    }
}
