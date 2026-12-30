//! 置き場。今の DivTerm とは別の名前にする。
#![allow(clippy::disallowed_types)]

use std::fs;
use std::io;
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt};
use std::path::{Path, PathBuf};

const NAME: &str = "divterm-next";
const FILES: [(&str, &str); 3] = [
    (
        ".claude-plugin/plugin.json",
        include_str!("../../plugin/.claude-plugin/plugin.json"),
    ),
    (
        "hooks/hooks.json",
        include_str!("../../plugin/hooks/hooks.json"),
    ),
    (
        "hooks/register.js",
        include_str!("../../plugin/hooks/register.js"),
    ),
];

fn home() -> io::Result<PathBuf> {
    let home = std::env::var_os("HOME").ok_or_else(|| io::Error::other("HOME がありません"))?;
    Ok(PathBuf::from(home))
}

fn made(folder: PathBuf) -> io::Result<PathBuf> {
    fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(&folder)?;
    Ok(folder)
}

pub fn state() -> io::Result<PathBuf> {
    made(home()?.join(".local/state").join(NAME))
}

pub fn socket() -> io::Result<PathBuf> {
    Ok(state()?.join("host.sock"))
}

/// herdr の道具（`vn`・GitHub のプラグイン）が話しかける口。
pub fn herdr_socket() -> io::Result<PathBuf> {
    Ok(state()?.join("herdr.sock"))
}

/// `herdr` の名前で呼べる、この命令へのリンク。`bin` には置かない。普段の `herdr` を隠さないため。
pub fn lay_herdr() -> io::Result<PathBuf> {
    let folder = made(home()?.join(".local/share").join(NAME).join("herdr"))?;
    let link = folder.join("herdr");
    let target = std::env::current_exe()?;
    if fs::read_link(&link).is_ok_and(|found| found == target) {
        return Ok(link);
    }
    let fresh = folder.join("herdr.new");
    let _ = fs::remove_file(&fresh);
    std::os::unix::fs::symlink(&target, &fresh)?;
    fs::rename(&fresh, &link)?;
    Ok(link)
}

/// Bark の宛先と、暗号の鍵。
pub fn bark() -> io::Result<PathBuf> {
    Ok(state()?.join("bark"))
}

/// 持ち主だけが読めるファイルを、作り直す。
pub fn write_private(path: &Path, text: &str) -> io::Result<()> {
    use std::io::Write;
    let _ = fs::remove_file(path);
    let mut file = fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(path)?;
    file.write_all(text.as_bytes())
}

/// 持ち主だけが読めるファイルを、入れ替える。途中で止まっても、前のものが残る。
pub fn write_private_bytes(path: &Path, bytes: &[u8]) -> io::Result<()> {
    use std::io::Write;
    let fresh = path.with_extension("new");
    let _ = fs::remove_file(&fresh);
    let mut file = fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(&fresh)?;
    file.write_all(bytes)?;
    fs::rename(&fresh, path)
}

/// 端末の預かり役が待つ口を置く所。
pub fn panes() -> io::Result<PathBuf> {
    made(state()?.join("panes"))
}

/// iPhone がつなぐ先。サーバーが書く。
pub fn address() -> io::Result<PathBuf> {
    Ok(state()?.join("address"))
}

pub fn tokens() -> io::Result<PathBuf> {
    Ok(state()?.join("tokens"))
}

/// 持ち主だけが読めるファイルに、書き足す。
pub fn append_private(path: &Path, text: &str) -> io::Result<()> {
    use std::io::Write;
    let mut file = fs::OpenOptions::new()
        .create(true)
        .append(true)
        .mode(0o600)
        .open(path)?;
    file.write_all(text.as_bytes())
}

/// プラグインを、版の名前のない道に置く。開いているシェルは、古い道を持ち続ける。
pub fn lay_plugin() -> io::Result<PathBuf> {
    let folder = made(home()?.join(".local/share").join(NAME))?.join("plugin");
    for (name, text) in FILES {
        let place = folder.join(name);
        if fs::read_to_string(&place).is_ok_and(|found| found == text) {
            continue;
        }
        if let Some(parent) = place.parent() {
            fs::create_dir_all(parent)?;
        }
        let fresh = place.with_extension("new");
        fs::write(&fresh, text)?;
        fs::rename(&fresh, &place)?;
    }
    Ok(folder)
}
