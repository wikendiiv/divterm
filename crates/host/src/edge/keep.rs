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
use std::time::Duration;

use serde_json::{Value, json};

use super::{place, wire};
use crate::prim::Size;

/// つなぎ直した相手に、流し直す量。
const PAST: usize = 256 << 10;
const WRITE_WAIT: Duration = Duration::from_secs(5);
const RETRY: Duration = Duration::from_secs(1);
const DRAIN: Duration = Duration::from_millis(150);

struct Shared {
    past: VecDeque<u8>,
    size: Size,
    clients: Vec<UnixStream>,
}

struct Keeper {
    shared: Mutex<Shared>,
    child: libc::pid_t,
    master: File,
    name: String,
    folder: String,
}

impl Keeper {
    fn lock(&self) -> MutexGuard<'_, Shared> {
        self.shared.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn hello(&self, size: Size) -> String {
        json!({"screen": {"name": self.name, "folder": self.folder, "size": wire::size_json(size)}})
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
        if value.get("close").is_some() {
            // 窓を閉じた時と同じ合図を、中のプログラムの組に送る
            // SAFETY: kill はメモリに触らない。child は、自分が起こした組の頭。
            unsafe { libc::kill(-keeper.child, libc::SIGHUP) };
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
    let folder = std::env::current_dir()?;
    let short = |path: &str| path.rsplit('/').next().unwrap_or(path).to_owned();

    let (master, slave) = open_pty(size)?;
    let mut child = Command::new(program);
    child
        .args(args)
        .env("TERM", "xterm-256color")
        .env("DIVTERM_NEXT_PANE", name)
        // この中で始めた claude は、何も付けなくても iPhone から見える
        .env("CLAUDE_CODE_PLUGIN_DIRS", place::lay_plugin()?)
        .env("DIVTERM_CLI", std::env::current_exe()?);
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
            past: VecDeque::new(),
            size,
            clients: Vec::new(),
        }),
        child: libc::pid_t::try_from(child.id()).map_err(io::Error::other)?,
        master: File::from(master),
        name: short(program),
        folder: short(&folder.to_string_lossy()),
    });
    let socket = place::panes()?.join(format!("{name}.sock"));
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

    let _ = child.wait();
    thread::sleep(DRAIN);
    let _ = std::fs::remove_file(&socket);
    Ok(())
}
