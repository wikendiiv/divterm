//! PC の端末から、預かり役の端末を見て、打つ。
#![allow(clippy::disallowed_types, unsafe_code)]

use std::io::{self, BufRead, BufReader, Read, Write};
use std::os::unix::net::UnixStream;
use std::os::unix::process::CommandExt;
use std::process::{Command, Stdio};
use std::thread;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use serde_json::{Value, json};

use super::{place, run, wire};
use crate::prim::Size;

const START_WAIT: Duration = Duration::from_millis(50);
const START_TRIES: u32 = 60;
const SIZE_WATCH: Duration = Duration::from_millis(250);

fn size() -> Option<Size> {
    // SAFETY: 数だけの構造体で、0 で埋めてよい。
    let mut window: libc::winsize = unsafe { std::mem::zeroed() };
    // SAFETY: window は書き込める大きさ。
    let done = unsafe { libc::ioctl(libc::STDOUT_FILENO, libc::TIOCGWINSZ, &raw mut window) };
    (done == 0)
        .then(|| Size::new(window.ws_col, window.ws_row))
        .flatten()
}

/// 押した鍵が、そのまま届くようにする。返すのは、元の設定。
fn raw() -> Option<libc::termios> {
    // SAFETY: 数だけの構造体で、0 で埋めてよい。
    let mut old: libc::termios = unsafe { std::mem::zeroed() };
    // SAFETY: old は書き込める大きさ。
    if unsafe { libc::tcgetattr(libc::STDIN_FILENO, &raw mut old) } != 0 {
        return None;
    }
    let mut new = old;
    // SAFETY: new は正しい termios。
    unsafe {
        libc::cfmakeraw(&raw mut new);
        libc::tcsetattr(libc::STDIN_FILENO, libc::TCSANOW, &raw const new);
    }
    Some(old)
}

fn restore(old: Option<libc::termios>) {
    if let Some(old) = old {
        // SAFETY: old は tcgetattr がくれた設定。
        unsafe { libc::tcsetattr(libc::STDIN_FILENO, libc::TCSANOW, &raw const old) };
    }
}

fn send(mut stream: &UnixStream, value: &Value) -> io::Result<()> {
    stream.write_all(format!("{value}\n").as_bytes())
}

pub fn attach(name: &str) -> io::Result<()> {
    let stream = UnixStream::connect(place::panes()?.join(format!("{name}.sock")))
        .map_err(|_| io::Error::other(format!("端末 {name} は、動いていません")))?;
    let old = raw();
    let typing = stream.try_clone()?;
    thread::spawn(move || {
        let mut bytes = [0u8; 4 << 10];
        let mut stdin = io::stdin().lock();
        while let Ok(count) = stdin.read(&mut bytes) {
            let Some(read) = bytes.get(..count).filter(|read| !read.is_empty()) else {
                break;
            };
            if send(&typing, &json!({"in": wire::packed(read)})).is_err() {
                break;
            }
        }
    });
    let sizing = stream.try_clone()?;
    thread::spawn(move || {
        let mut told = None;
        loop {
            let now = size();
            if now != told {
                told = now;
                let sent = now.map(|now| send(&sizing, &json!({"size": wire::size_json(now)})));
                if sent.is_some_and(|sent| sent.is_err()) {
                    break;
                }
            }
            thread::sleep(SIZE_WATCH);
        }
    });
    let mut stdout = io::stdout().lock();
    for line in BufReader::new(&stream).lines().map_while(Result::ok) {
        let value: Option<Value> = serde_json::from_str(&line).ok();
        if let Some(bytes) = value
            .as_ref()
            .and_then(|value| value.get("out"))
            .and_then(wire::bytes_of)
        {
            stdout.write_all(bytes.raw())?;
            stdout.flush()?;
        }
    }
    restore(old);
    println!("\r\n[端末 {name} は終わりました]");
    Ok(())
}

pub fn list() -> io::Result<()> {
    let names = std::fs::read_dir(place::panes()?)?
        .flatten()
        .filter_map(|entry| {
            let path = entry.path();
            let name = path.file_stem()?.to_str()?.to_owned();
            UnixStream::connect(&path).is_ok().then_some(name)
        });
    for name in names {
        println!("{name}");
    }
    Ok(())
}

/// 預かり役を、切り離して起こす。口ができるまで待つ。
fn launch(name: &str, size: Size, order: &[String]) -> io::Result<()> {
    launch_in(name, size, order, None)
}

fn launch_in(
    name: &str,
    size: Size,
    order: &[String],
    folder: Option<&std::path::Path>,
) -> io::Result<()> {
    let socket = place::panes()?.join(format!("{name}.sock"));
    // もう動いていれば、そのまま使う。再起動の後に残った口は、消す
    if UnixStream::connect(&socket).is_ok() {
        return Ok(());
    }
    let _ = std::fs::remove_file(&socket);
    let mut keeper = Command::new(std::env::current_exe()?);
    keeper
        .arg("keep")
        .arg(name)
        .arg(size.cols().to_string())
        .arg(size.rows().to_string())
        .args(order);
    if let Some(folder) = folder {
        keeper.current_dir(folder);
    }
    keeper
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    // SAFETY: fork の後、exec の前に、合図に安全な呼び出しだけをする。
    unsafe {
        keeper.pre_exec(|| {
            libc::setsid();
            Ok(())
        });
    }
    keeper.spawn()?;
    for _ in 0..START_TRIES {
        if socket.exists() {
            return Ok(());
        }
        thread::sleep(START_WAIT);
    }
    Err(io::Error::other("端末を始められません"))
}

/// `spawn <名前> <桁> <行> [命令…]`。アプリが、新しいペインのために呼ぶ。
pub fn spawn(rest: &[String]) -> io::Result<()> {
    let bad = || io::Error::other("spawn <名前> <桁> <行> [命令…]");
    let [name, cols, rows, order @ ..] = rest else {
        return Err(bad());
    };
    let is_plain = name.len() <= 24
        && name
            .bytes()
            .all(|byte| byte.is_ascii_alphanumeric() || byte == b'-');
    let size = Size::new(
        cols.parse().map_err(|_| bad())?,
        rows.parse().map_err(|_| bad())?,
    );
    let size = size
        .filter(|_| is_plain && !name.is_empty())
        .ok_or_else(bad)?;
    run::ensure_host()?;
    launch(name, size, order)
}

/// iPhone から頼まれた端末を 1 枚、新しい名前で始める。そばの端末が今いるフォルダで。なければ、ホームで。
pub fn fresh(near: Option<&str>) -> io::Result<()> {
    let since = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |since| since.as_millis());
    // 口の道には長さの限りがあるので、名前は短くする（36 進）
    let digits = b"0123456789abcdefghijklmnopqrstuvwxyz";
    let mut left = since;
    let mut short = Vec::new();
    while left > 0 {
        let digit = usize::try_from(left % 36)
            .ok()
            .and_then(|at| digits.get(at));
        short.extend(digit.copied());
        left /= 36;
    }
    short.reverse();
    let name = format!("p{}", String::from_utf8_lossy(&short));
    let size = Size::new(80, 24).ok_or_else(|| io::Error::other("大きさ"))?;
    let home = std::env::var_os("HOME").map(std::path::PathBuf::from);
    // 預かり役が、今いるフォルダを控えに書いている
    let kept = near
        .and_then(|near| {
            place::panes()
                .ok()
                .map(|panes| panes.join(format!("{near}.json")))
        })
        .and_then(|record| std::fs::read_to_string(record).ok())
        .and_then(|text| serde_json::from_str::<Value>(&text).ok())
        .and_then(|record| record.get("folder")?.as_str().map(str::to_owned));
    let folder = kept
        .map(std::path::PathBuf::from)
        .filter(|folder| folder.is_dir())
        .or(home)
        .ok_or_else(|| io::Error::other("HOME がありません"))?;
    launch_in(&name, size, &[], Some(&folder))
}

/// 預かり役を、この端末から切り離して起こし、そこにつなぐ。
pub fn shell(order: &[String]) -> io::Result<()> {
    run::ensure_host()?;
    // 大きさの分からない端末では、80 桁 24 行にする
    let size = size()
        .or_else(|| Size::new(80, 24))
        .ok_or_else(|| io::Error::other("端末の大きさが分かりません"))?;
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |since| since.as_secs());
    let name = format!("{:x}-{:x}", now, std::process::id());
    launch(&name, size, order)?;
    attach(&name)
}
