//! 端末の預かり役。PTY を持ち、サーバーや PC が落ちても、中のプログラムを続ける。
//! 話すのは行の JSON：来るのは `{"in":…}` と `{"size":[桁,行]}`、送るのは `{"screen":…}`・`{"out":…}`・`{"size":…}`。
#![allow(clippy::disallowed_types, unsafe_code)]

use std::collections::VecDeque;
use std::fs::File;
use std::io::{self, BufRead, BufReader, Read, Write};
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd};
use std::os::unix::net::{UnixListener, UnixStream};
use std::os::unix::process::CommandExt;
use std::process::{Command, Stdio};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};
use std::thread;
use std::time::{Duration, Instant};

use serde_json::{Value, json};

use super::{place, wire};
use crate::prim::Size;

/// つなぎ直した相手に、流し直す量。
const PAST: usize = 256 << 10;
const WRITE_WAIT: Duration = Duration::from_secs(5);
const RETRY: Duration = Duration::from_secs(1);
const DRAIN: Duration = Duration::from_millis(150);
const SAVE_EVERY: Duration = Duration::from_secs(2);
const READY_EVERY: Duration = Duration::from_millis(200);
/// シェルが 1 行を待つまで、これだけ待つ。
const READY_TRIES: u32 = 150;
const PASTE_ON: &[u8] = b"\x1b[?2004h";
const PASTE_OFF: &[u8] = b"\x1b[?2004l";
const BEFORE: &[u8] = "\r\n\x1b[2m── ここまで、前の続き ──\x1b[0m\r\n".as_bytes();

/// 会話の印は、英数字と `-`。シェルに打つので、ほかの字は通さない。
fn is_session(session: &str) -> bool {
    let is_plain = |byte: u8| byte.is_ascii_alphanumeric() || byte == b'-';
    (8..=64).contains(&session.len()) && session.bytes().all(is_plain)
}

/// 中のプログラムが、今いるフォルダ。
fn folder_of(pid: libc::pid_t) -> Option<String> {
    // SAFETY: 数と字の並びだけの構造体で、0 で埋めてよい。
    let mut info: libc::proc_vnodepathinfo = unsafe { std::mem::zeroed() };
    let size = libc::c_int::try_from(std::mem::size_of::<libc::proc_vnodepathinfo>()).ok()?;
    // SAFETY: info は size の大きさで、書き込める。
    let wrote = unsafe {
        libc::proc_pidinfo(
            pid,
            libc::PROC_PIDVNODEPATHINFO,
            0,
            (&raw mut info).cast(),
            size,
        )
    };
    if wrote != size {
        return None;
    }
    // SAFETY: 道は、NUL で終わる字の並びとして書かれる。
    let path = unsafe { std::ffi::CStr::from_ptr(info.pvi_cdir.vip_path.as_ptr().cast()) };
    path.to_str()
        .ok()
        .filter(|path| !path.is_empty())
        .map(str::to_owned)
}

/// 再起動の後に戻すための控え。フォルダ・会話の印・命令と、画面。
fn save(keeper: &Keeper, order: &[String], record: &std::path::Path, log: &std::path::Path) {
    let mut told = String::new();
    loop {
        thread::sleep(SAVE_EVERY);
        let (session, past) = {
            let mut shared = keeper.lock();
            let is_dirty = shared.saved == Saved::Dirty;
            let past = is_dirty.then(|| shared.past.iter().copied().collect::<Vec<u8>>());
            shared.saved = Saved::Clean;
            (shared.session.clone(), past)
        };
        let now = json!({"folder": folder_of(keeper.child), "session": session, "order": order})
            .to_string();
        if now != told && place::write_private(record, &now).is_ok() {
            told = now;
        }
        if let Some(past) = past {
            let _ = place::write_private_bytes(log, &past);
        }
    }
}

/// シェルが 1 行を待っていると確かめてから、`claude` を同じ会話で開き直す。
/// 4 つが全部そろった時だけ打つ：貼り付けの印が入、ECHO が切、ICANON が切、前面の組にいるのがシェルだけ。
fn resume(keeper: &Keeper, session: &str) {
    for _ in 0..READY_TRIES {
        thread::sleep(READY_EVERY);
        // SAFETY: 数だけの構造体で、0 で埋めてよい。
        let mut modes: libc::termios = unsafe { std::mem::zeroed() };
        let master = keeper.master.as_raw_fd();
        // SAFETY: master は開いた PTY で、modes は書き込める。
        let (read, front) = unsafe {
            (
                libc::tcgetattr(master, &raw mut modes),
                libc::tcgetpgrp(master),
            )
        };
        let is_quiet = read == 0 && modes.c_lflag & (libc::ECHO | libc::ICANON) == 0;
        if is_quiet && front == keeper.child && keeper.lock().paste == Paste::On {
            let _ = (&keeper.master).write_all(format!("claude --resume {session}\r").as_bytes());
            return;
        }
    }
}

struct Shared {
    past: VecDeque<u8>,
    size: Size,
    clients: Vec<UnixStream>,
    /// 中で動いている `claude` の会話の印。
    session: Option<String>,
    /// 貼り付けの印（2004）が入か。シェルが 1 行を待っている目安。
    paste: Paste,
    saved: Saved,
    closing: Closing,
}

/// 閉じるよう頼まれたか。
#[derive(Clone, Copy, PartialEq)]
enum Closing {
    No,
    Asked,
}

/// 閉じる合図の間の待ち。`claude` は、初めの合図では終わらないことがある。
const CLOSE_WAIT: Duration = Duration::from_secs(3);

/// 組に、まだ誰かいるか。
fn is_alive(group: libc::pid_t) -> bool {
    // SAFETY: 合図 0 の kill は、いるかを見るだけ。
    unsafe { libc::kill(-group, 0) == 0 }
}

/// 中のプログラムの組を終わらせる。窓を閉じた時の合図から始め、残っていれば強くする。
fn end(group: libc::pid_t) {
    for signal in [libc::SIGHUP, libc::SIGTERM, libc::SIGKILL] {
        // SAFETY: kill はメモリに触らない。group は、自分が起こした組の頭。
        unsafe { libc::kill(-group, signal) };
        let asked = Instant::now();
        while is_alive(group) && asked.elapsed() < CLOSE_WAIT {
            thread::sleep(Duration::from_millis(100));
        }
        if !is_alive(group) {
            return;
        }
    }
}

#[derive(Clone, Copy, PartialEq)]
enum Paste {
    On,
    Off,
}

/// 控えに、まだ書いていない出力があるか。
#[derive(Clone, Copy, PartialEq)]
enum Saved {
    Clean,
    Dirty,
}

struct Keeper {
    shared: Mutex<Shared>,
    child: libc::pid_t,
    master: File,
    name: String,
    folder: String,
    /// 口の名前。
    id: String,
}

impl Keeper {
    fn lock(&self) -> MutexGuard<'_, Shared> {
        self.shared.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn hello(&self, size: Size) -> String {
        json!({"screen": {"pane": self.id, "name": self.name, "folder": self.folder, "size": wire::size_json(size)}})
            .to_string()
    }
}

fn tell(clients: &mut Vec<UnixStream>, line: &str) {
    let text = format!("{line}\n");
    clients.retain_mut(|client| client.write_all(text.as_bytes()).is_ok());
}

fn window(size: Size) -> libc::winsize {
    libc::winsize {
        ws_row: size.rows(),
        ws_col: size.cols(),
        ws_xpixel: 0,
        ws_ypixel: 0,
    }
}

fn open_pty(size: Size) -> io::Result<(OwnedFd, OwnedFd)> {
    let (mut master, mut slave) = (0, 0);
    let mut window = window(size);
    // SAFETY: 2 つの番号は書き込める。名前と termios は要らないので、空。
    let done = unsafe {
        libc::openpty(
            &raw mut master,
            &raw mut slave,
            std::ptr::null_mut(),
            std::ptr::null_mut(),
            &raw mut window,
        )
    };
    if done != 0 {
        return Err(io::Error::last_os_error());
    }
    // SAFETY: 今 openpty がくれた番号で、ほかの持ち主はいない。
    Ok(unsafe { (OwnedFd::from_raw_fd(master), OwnedFd::from_raw_fd(slave)) })
}

/// 相手を足す。先に、これまでの出力を流し直す。
fn join(keeper: &Keeper, mut client: UnixStream) {
    let _ = client.set_write_timeout(Some(WRITE_WAIT));
    let mut shared = keeper.lock();
    let past: Vec<u8> = shared.past.iter().copied().collect();
    let hello = keeper.hello(shared.size);
    let replay = json!({"out": wire::packed(&past)});
    let lines = if past.is_empty() {
        format!("{hello}\n")
    } else {
        format!("{hello}\n{replay}\n")
    };
    if client.write_all(lines.as_bytes()).is_ok() {
        shared.clients.push(client);
    }
}

fn listen(keeper: &Keeper, stream: &UnixStream) {
    let Ok(reader) = stream.try_clone() else {
        return;
    };
    for line in BufReader::new(reader).lines().map_while(Result::ok) {
        let Ok(value) = serde_json::from_str::<Value>(&line) else {
            continue;
        };
        if let Some(bytes) = value.get("in").and_then(wire::bytes_of) {
            let _ = (&keeper.master).write_all(bytes.raw());
        }
        if let Some(claude) = value.get("claude") {
            let session = claude.as_str().filter(|session| is_session(session));
            let mut shared = keeper.lock();
            shared.session = session.map(str::to_owned);
            shared.saved = Saved::Dirty;
        }
        if value.get("close").is_some() {
            let was = std::mem::replace(&mut keeper.lock().closing, Closing::Asked);
            if was == Closing::No {
                let group = keeper.child;
                thread::spawn(move || end(group));
            }
        }
        if let Some(size) = value.get("size").and_then(wire::size_of) {
            let window = window(size);
            // SAFETY: master は開いた PTY で、window は正しい大きさ。
            unsafe {
                libc::ioctl(
                    keeper.master.as_raw_fd(),
                    libc::TIOCSWINSZ,
                    &raw const window,
                )
            };
            let mut shared = keeper.lock();
            shared.size = size;
            tell(
                &mut shared.clients,
                &json!({"size": wire::size_json(size)}).to_string(),
            );
        }
    }
}

fn serve(keeper: &Arc<Keeper>, stream: UnixStream) {
    if let Ok(client) = stream.try_clone() {
        join(keeper, client);
        listen(keeper, &stream);
    }
}

fn print(keeper: &Keeper) {
    let mut bytes = [0u8; 16 << 10];
    let mut master = &keeper.master;
    while let Ok(count) = master.read(&mut bytes) {
        let Some(read) = bytes.get(..count).filter(|read| !read.is_empty()) else {
            break;
        };
        let mut shared = keeper.lock();
        // 境目で切れた印は見落とすが、次の 1 行でまた来る
        let has = |mark: &[u8]| read.windows(mark.len()).any(|part| part == mark);
        let is_on = (shared.paste == Paste::On || has(PASTE_ON)) && !has(PASTE_OFF);
        shared.paste = if is_on { Paste::On } else { Paste::Off };
        shared.saved = Saved::Dirty;
        shared.past.extend(read);
        let over = shared.past.len().saturating_sub(PAST);
        shared.past.drain(..over);
        tell(
            &mut shared.clients,
            &json!({"out": wire::packed(read)}).to_string(),
        );
    }
}

/// `keep <名前> <桁> <行> [命令…]`。前で動く。始める側が、切り離して起こす。
pub fn keep(rest: &[String]) -> io::Result<()> {
    let bad = || io::Error::other("keep <名前> <桁> <行> [命令…]");
    let [name, cols, rows, order @ ..] = rest else {
        return Err(bad());
    };
    let size = Size::new(
        cols.parse().map_err(|_| bad())?,
        rows.parse().map_err(|_| bad())?,
    )
    .ok_or_else(bad)?;
    let shell = std::env::var("SHELL").unwrap_or_else(|_| "/bin/zsh".to_owned());
    let (program, args) = order
        .split_first()
        .map_or((shell.as_str(), &[][..]), |(first, more)| {
            (first.as_str(), more)
        });
    let panes = place::panes()?;
    let (record, log) = (
        panes.join(format!("{name}.json")),
        panes.join(format!("{name}.log")),
    );
    // 前の控えがあれば、再起動の後。同じフォルダで始め、前の画面を先に見せる
    let former: Option<serde_json::Value> = std::fs::read_to_string(&record)
        .ok()
        .and_then(|text| serde_json::from_str(&text).ok());
    let kept = |key: &str| {
        former
            .as_ref()
            .and_then(|former| former.get(key)?.as_str().map(str::to_owned))
    };
    let folder = kept("folder")
        .map(std::path::PathBuf::from)
        .filter(|folder| folder.is_dir());
    let folder = folder.map_or_else(std::env::current_dir, Ok)?;
    let pending = kept("session").filter(|session| is_session(session));
    let before: VecDeque<u8> = std::fs::read(&log)
        .map(|past| past.into_iter().chain(BEFORE.iter().copied()).collect())
        .unwrap_or_default();
    let short = |path: &str| path.rsplit('/').next().unwrap_or(path).to_owned();

    let (master, slave) = open_pty(size)?;
    let mut child = Command::new(program);
    if order.is_empty() {
        // 端末のアプリと同じに、ログインシェルとして始める。Finder から開いても、PATH がいつもの形になる
        child.arg0(format!("-{}", short(program)));
    }
    child
        .args(args)
        .env("TERM", "xterm-256color")
        .current_dir(&folder)
        .env("DIVTERM_NEXT_PANE", name)
        // この中で始めた claude は、何も付けなくても iPhone から見える
        .env("CLAUDE_CODE_PLUGIN_DIRS", place::lay_plugin()?)
        .env("DIVTERM_CLI", std::env::current_exe()?);
    herdr_env(&mut child, name)?;
    child
        .stdin(Stdio::from(slave.try_clone()?))
        .stdout(Stdio::from(slave.try_clone()?))
        .stderr(Stdio::from(slave));
    // SAFETY: fork の後、exec の前に、合図に安全な呼び出しだけをする。
    unsafe {
        child.pre_exec(|| {
            libc::setsid();
            libc::ioctl(0, libc::TIOCSCTTY.into(), 0);
            Ok(())
        });
    }
    let mut child = child.spawn()?;

    let keeper = Arc::new(Keeper {
        shared: Mutex::new(Shared {
            past: before,
            size,
            clients: Vec::new(),
            session: None,
            paste: Paste::Off,
            saved: Saved::Clean,
            closing: Closing::No,
        }),
        child: libc::pid_t::try_from(child.id()).map_err(io::Error::other)?,
        master: File::from(master),
        name: short(program),
        folder: short(&folder.to_string_lossy()),
        id: name.clone(),
    });
    let socket = panes.join(format!("{name}.sock"));
    let _ = std::fs::remove_file(&socket);
    let listener = UnixListener::bind(&socket)?;

    let printing = Arc::clone(&keeper);
    thread::spawn(move || print(&printing));
    let accepting = Arc::clone(&keeper);
    thread::spawn(move || {
        for stream in listener.incoming().flatten() {
            let serving = Arc::clone(&accepting);
            thread::spawn(move || serve(&serving, stream));
        }
    });
    // サーバーが替わっても、つなぎ直す
    let reporting = Arc::clone(&keeper);
    thread::spawn(move || {
        loop {
            if let Ok(stream) = place::socket().and_then(UnixStream::connect) {
                serve(&reporting, stream);
            }
            thread::sleep(RETRY);
        }
    });

    let saving = Arc::clone(&keeper);
    let (order, kept_record, kept_log) = (order.to_vec(), record.clone(), log.clone());
    thread::spawn(move || save(&saving, &order, &kept_record, &kept_log));
    if let Some(session) = pending {
        let resuming = Arc::clone(&keeper);
        thread::spawn(move || resume(&resuming, &session));
    }

    let _ = child.wait();
    // 閉じる時は、組の残り（シェルの中で動いていた `claude` など）が終わるのを待つ
    let asked = Instant::now();
    while keeper.lock().closing == Closing::Asked
        && is_alive(keeper.child)
        && asked.elapsed() < CLOSE_WAIT * 3
    {
        thread::sleep(Duration::from_millis(100));
    }
    thread::sleep(DRAIN);
    // 中のプログラムが終わった。控えも消す。Mac の終了で止められた時は、ここに来ないので、控えが残る
    for gone in [&socket, &record, &log] {
        let _ = std::fs::remove_file(gone);
    }
    Ok(())
}

const HERDR_NAMES: [(&str, &str); 2] = [
    ("DIVTERM_NEXT_TAB", "HERDR_TAB_ID"),
    ("DIVTERM_NEXT_SPACE", "HERDR_WORKSPACE_ID"),
];

/// herdr の道具に見せる、まわりのこと。PC のアプリが、設定を見て頼んだ時だけ渡す。
///
/// 渡さない時は、親から来た `HERDR_` も消す。残ると、中の道具が、普段の herdr に話しかける。
fn herdr_env(child: &mut Command, name: &str) -> io::Result<()> {
    let is_asked = std::env::var_os("DIVTERM_NEXT_HERDR").is_some();
    let inherited = std::env::vars_os().filter_map(|(key, _)| key.into_string().ok());
    // プラグインのペインに見せるもの（`HERDR_PLUGIN_`）は、PC のアプリが作って渡してくる
    let dropped =
        |key: &String| key.starts_with("HERDR_") && !(is_asked && key.starts_with("HERDR_PLUGIN_"));
    for key in inherited.filter(dropped) {
        child.env_remove(key);
    }
    if !is_asked {
        return Ok(());
    }
    let command = place::lay_herdr()?;
    // ソケットと命令は、必ず組で渡す。片方だけだと、道具は、残りを普段の herdr のもので補う。
    // `HERDR_ENV` があると、本物の `herdr` は、この口で自分のサーバーを始めない
    child
        .env("HERDR_ENV", "1")
        .env("HERDR_SOCKET_PATH", place::herdr_socket()?)
        .env("HERDR_BIN_PATH", &command)
        .env("HERDR_PANE_ID", name);
    for (ours, theirs) in HERDR_NAMES {
        if let Some(value) = std::env::var_os(ours) {
            child.env(theirs, value);
        }
    }
    let mut path = std::env::var_os("PATH").unwrap_or_else(|| "/usr/bin:/bin".into());
    path.push(":");
    path.push(command.parent().unwrap_or(&command));
    child.env("PATH", path);
    Ok(())
}
