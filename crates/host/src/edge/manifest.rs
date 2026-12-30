//! herdr のプラグインの決まり（`herdr-plugin.toml`）を読み、PC のアプリが使う形（JSON）で出す。
//! 使うのは `id`・`platforms`・`[[actions]]`・`[[panes]]`・`[[link_handlers]]`。イベントは動かさない。
#![allow(clippy::disallowed_types)]

use std::io::{self, Read};
use std::path::Path;

use serde_json::{Value, json};

/// FIFO や大きなファイルで止まらない。
const LONGEST: u64 = 1 << 20;
const LONGEST_NAME: usize = 120;

fn bad(why: &str) -> io::Error {
    io::Error::other(why.to_owned())
}

/// herdr と同じ：英数字と `:._-`。`id` は置き場の道に入るので、`../` を通さない。
fn is_name(name: &str, allows_dot: Allowed) -> bool {
    let is_plain = |letter: char| {
        letter.is_ascii_alphanumeric()
            || matches!(letter, ':' | '_' | '-')
            || (letter == '.' && allows_dot == Allowed::Dots)
    };
    !name.is_empty()
        && name.len() <= LONGEST_NAME
        && name != "."
        && name != ".."
        && name.chars().all(is_plain)
}

#[derive(Clone, Copy, PartialEq)]
enum Allowed {
    Dots,
    NoDots,
}

fn text<'a>(table: &'a Value, key: &str) -> Option<&'a str> {
    table.get(key).and_then(Value::as_str)
}

fn command(table: &Value) -> Option<Vec<&str>> {
    let words = table.get("command")?.as_array()?;
    let words: Option<Vec<&str>> = words.iter().map(Value::as_str).collect();
    words.filter(|words| !words.is_empty())
}

fn each<'a>(all: &'a Value, key: &str) -> impl Iterator<Item = &'a Value> {
    all.get(key).and_then(Value::as_array).into_iter().flatten()
}

fn read(folder: &Path) -> io::Result<Value> {
    let file = std::fs::File::open(folder.join("herdr-plugin.toml"))?;
    if !file.metadata()?.is_file() {
        return Err(bad("herdr-plugin.toml が、ふつうのファイルではありません"));
    }
    let mut raw = String::new();
    file.take(LONGEST).read_to_string(&mut raw)?;
    let all: Value = toml::from_str(&raw).map_err(|_| bad("herdr-plugin.toml を読めません"))?;
    let id = text(&all, "id").filter(|id| is_name(id, Allowed::Dots));
    let id = id.ok_or_else(|| bad("id が使えない名前です"))?;
    let platforms = each(&all, "platforms").filter_map(Value::as_str);
    if !platforms.into_iter().any(|platform| platform == "macos") {
        return Err(bad("platforms に macos がありません"));
    }
    let named = |table: &Value| {
        text(table, "id")
            .filter(|id| is_name(id, Allowed::NoDots))
            .map(str::to_owned)
    };
    let actions = each(&all, "actions")
        .map(|action| Some(json!({"id": named(action)?, "command": command(action)?})));
    let actions: Option<Vec<Value>> = actions.collect();
    let actions = actions.ok_or_else(|| bad("操作の名前か命令が、使えません"))?;
    let panes = each(&all, "panes").map(|pane| {
        let placement = text(pane, "placement").unwrap_or("split");
        Some(json!({"id": named(pane)?, "placement": placement, "command": command(pane)?}))
    });
    let panes: Option<Vec<Value>> = panes.collect();
    let panes = panes.ok_or_else(|| bad("ペインの名前か命令が、使えません"))?;
    let links = each(&all, "link_handlers").map(|link| {
        let action = text(link, "action")?;
        let is_known = actions
            .iter()
            .any(|known| known.get("id").and_then(Value::as_str) == Some(action));
        is_known.then(|| Some(json!({"pattern": text(link, "pattern")?, "action": action})))?
    });
    let links: Option<Vec<Value>> = links.collect();
    let links = links.ok_or_else(|| bad("リンクの相手の操作がありません"))?;
    Ok(json!({"id": id, "root": folder, "actions": actions, "panes": panes, "links": links}))
}

pub fn print(folder: &str) -> io::Result<()> {
    // プラグインは `herdr` の命令を呼ぶ。ペインが 1 枚もない時にも、あるようにする
    super::place::lay_herdr()?;
    let folder = Path::new(folder).canonicalize()?;
    println!("{}", read(&folder)?);
    Ok(())
}
