//! `herdr` の名前で呼ばれたとき。本物が入っていない人のために、道具が使う書き方だけを受ける。
//!
//! 出し方と終わりの番号は、本物（herdr の src/cli、Apache-2.0）に合わせる。
#![allow(clippy::disallowed_types)]

use std::env;
use std::ffi::OsStr;
use std::io::{BufRead, BufReader, Write};
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::time::Duration;

use serde_json::{Map, Value, json};

const FAILED: u8 = 1;
const MISUSED: u8 = 2;
/// 替わる間は、次のサーバーが受け取るまで答えない。
const ANSWER_WAIT: Duration = Duration::from_secs(15);

const USAGE: &str = "DivTerm の中の herdr です。使えるのは、次のものだけです
  herdr pane list [--workspace ID]
  herdr pane get <ペイン>
  herdr pane close <ペイン>
  herdr pane focus --direction left|right|up|down [--pane ID]
  herdr pane resize --direction left|right|up|down [--amount 0.05] [--pane ID]
  herdr pane input [<ペイン>|--pane ID] --right-click herdr|pane
  herdr pane report-metadata <ペイン> --source ID [--token 名前=値] [--clear-token 名前]
  herdr tab list [--workspace ID]
  herdr tab focus <タブ>
  herdr tab rename <タブ> <名前>
  herdr workspace list
  herdr workspace report-metadata <Space> --source ID [--token 名前=値] [--clear-token 名前]
  herdr notification show <題> [--body 文]
  herdr plugin action invoke <操作> [--plugin ID]
  herdr plugin pane open --plugin ID --entrypoint ID [--placement tab|split] [--workspace ID]
    [--target-pane ID] [--direction right|down] [--cwd 道] [--env 名前=値] [--focus|--no-focus]
  herdr plugin pane focus <ペイン>
  herdr plugin pane close <ペイン>";

/// 値を取らない指定。
const FLAGS: [&str; 2] = ["focus", "no-focus"];
const OPENING: [&str; 10] = [
    "plugin",
    "entrypoint",
    "placement",
    "workspace",
    "target-pane",
    "direction",
    "cwd",
    "env",
    "focus",
    "no-focus",
];

pub fn is_called() -> bool {
    let name = env::args_os().next().map(PathBuf::from);
    name.as_deref().and_then(Path::file_name) == Some(OsStr::new("herdr"))
}

pub fn main() -> u8 {
    let words: Vec<String> = env::args_os()
        .skip(1)
        .map(|word| word.to_string_lossy().into_owned())
        .collect();
    let Some(order) = Order::read(&words) else {
        eprintln!("{USAGE}");
        return MISUSED;
    };
    match order.send() {
        Ok(answer) if answer.get("error").is_some() => {
            eprintln!("{answer}");
            FAILED
        }
        Ok(answer) => {
            if order.voice == Voice::Spoken {
                println!("{answer}");
            }
            0
        }
        Err(problem) => {
            let error = json!({"code": "server_not_running", "message": problem});
            eprintln!("{}", json!({"id": order.id(), "error": error}));
            FAILED
        }
    }
}

struct Order {
    method: String,
    params: Map<String, Value>,
    voice: Voice,
}

/// できたときに、答えを出すか。
#[derive(Clone, Copy, PartialEq)]
enum Voice {
    Spoken,
    Silent,
}

/// 並びの中の 1 語と、`--名前 値` の組。
#[derive(Default)]
struct Words {
    plain: Vec<String>,
    options: Vec<(String, String)>,
}

impl Words {
    fn split(words: &[String]) -> Option<Words> {
        let mut found = Words::default();
        let mut words = words.iter();
        while let Some(word) = words.next() {
            match word.strip_prefix("--") {
                Some(name) => {
                    let (name, value) = match name.split_once('=') {
                        Some((name, value)) => (name, value.to_owned()),
                        None if FLAGS.contains(&name) => (name, String::new()),
                        None => (name, words.next()?.clone()),
                    };
                    found.options.push((name.to_owned(), value));
                }
                None => found.plain.push(word.clone()),
            }
        }
        Some(found)
    }

    fn has_only(&self, names: &[&str]) -> bool {
        let mut options = self.options.iter();
        options.all(|(name, _)| names.contains(&name.as_str()))
    }

    fn option(&self, wanted: &str) -> Option<&str> {
        let mut options = self.options.iter().rev();
        let found = options.find(|(name, _)| name == wanted);
        found.map(|(_, value)| value.as_str())
    }

    /// `--env 名前=値` の全部。
    fn variables(&self) -> Option<Value> {
        let given = self.options.iter().filter(|(name, _)| name == "env");
        let pairs = given.map(|(_, pair)| {
            let (name, value) = pair.split_once('=')?;
            Some((name.to_owned(), Value::from(value)))
        });
        pairs.collect::<Option<Map<_, _>>>().map(Value::from)
    }

    /// 1 語だけのとき。
    fn only(&self) -> Option<&str> {
        match self.plain.as_slice() {
            [word] => Some(word),
            _ => None,
        }
    }

    /// 印の付け外し。1 つもなければ None。
    fn tokens(&self) -> Option<Value> {
        self.option("source").filter(|source| !source.is_empty())?;
        let mut tokens = Map::new();
        for (name, value) in &self.options {
            match name.as_str() {
                "token" => {
                    let (key, value) = value.split_once('=')?;
                    tokens.insert(key.to_owned(), value.into());
                }
                "clear-token" => drop(tokens.insert(value.clone(), Value::Null)),
                _ => {}
            }
        }
        (!tokens.is_empty()).then_some(tokens.into())
    }
}

impl Order {
    /// 知らない書き方は None。意味の分からないものを捨てて、残りだけを行わない。
    fn read(words: &[String]) -> Option<Order> {
        let (group, rest) = words.split_first()?;
        let (verb, rest) = rest.split_first()?;
        let (verb, rest) = match (group.as_str(), verb.as_str()) {
            ("plugin", kind @ ("action" | "pane")) => {
                let (last, rest) = rest.split_first()?;
                (format!("{kind} {last}"), rest)
            }
            _ => (verb.clone(), rest),
        };
        let words = Words::split(rest)?;
        let given = |name: &str| words.option(name).map(Value::from);
        let is_bare = words.plain.is_empty();
        let marks = ["source", "token", "clear-token"];
        let (method, params, voice): (_, Vec<(&str, Option<Value>)>, _) =
            match (group.as_str(), verb.as_str()) {
                ("pane" | "tab", "list") if is_bare && words.has_only(&["workspace"]) => (
                    format!("{group}.list"),
                    vec![("workspace_id", given("workspace"))],
                    Voice::Spoken,
                ),
                ("workspace", "list") if is_bare && words.has_only(&[]) => {
                    ("workspace.list".to_owned(), vec![], Voice::Spoken)
                }
                ("pane", "get" | "close") if words.has_only(&[]) => (
                    format!("pane.{verb}"),
                    vec![("pane_id", Some(words.only()?.into()))],
                    Voice::Spoken,
                ),
                ("pane", "focus") if is_bare && words.has_only(&["direction", "pane"]) => (
                    "pane.focus_direction".to_owned(),
                    vec![
                        ("direction", Some(given("direction")?)),
                        ("pane_id", given("pane")),
                    ],
                    Voice::Spoken,
                ),
                ("pane", "resize")
                    if is_bare && words.has_only(&["direction", "pane", "amount"]) =>
                {
                    let amount = words.option("amount").map(str::parse::<f64>);
                    let amount = amount.transpose().ok()?.map(Value::from);
                    (
                        "pane.resize".to_owned(),
                        vec![
                            ("direction", Some(given("direction")?)),
                            ("pane_id", given("pane")),
                            ("amount", amount),
                        ],
                        Voice::Spoken,
                    )
                }
                ("pane", "input") if words.has_only(&["pane", "right-click"]) => {
                    let pane = match (words.only(), words.option("pane")) {
                        (Some(pane), None) => pane,
                        (None, Some(pane)) if is_bare => pane,
                        _ => return None,
                    };
                    (
                        "pane.input.set".to_owned(),
                        vec![
                            ("pane_id", Some(pane.into())),
                            ("right_click", Some(given("right-click")?)),
                        ],
                        Voice::Spoken,
                    )
                }
                ("pane" | "workspace", "report-metadata") if words.has_only(&marks) => (
                    format!("{group}.report_metadata"),
                    vec![
                        (
                            if group == "pane" {
                                "pane_id"
                            } else {
                                "workspace_id"
                            },
                            Some(words.only()?.into()),
                        ),
                        ("source", given("source")),
                        ("tokens", Some(words.tokens()?)),
                    ],
                    Voice::Silent,
                ),
                ("tab", "focus") if words.has_only(&[]) => (
                    "tab.focus".to_owned(),
                    vec![("tab_id", Some(words.only()?.into()))],
                    Voice::Spoken,
                ),
                ("tab", "rename") if words.has_only(&[]) => {
                    let (tab, name) = words.plain.split_first()?;
                    let name = (!name.is_empty()).then(|| name.join(" "))?;
                    (
                        "tab.rename".to_owned(),
                        vec![
                            ("tab_id", Some(tab.clone().into())),
                            ("label", Some(name.into())),
                        ],
                        Voice::Spoken,
                    )
                }
                ("notification", "show") if words.has_only(&["body", "position", "sound"]) => (
                    "notification.show".to_owned(),
                    vec![
                        ("title", Some(words.only()?.into())),
                        ("body", given("body")),
                    ],
                    Voice::Spoken,
                ),
                ("plugin", "action invoke") if words.has_only(&["plugin"]) => (
                    "plugin.action.invoke".to_owned(),
                    vec![
                        ("action_id", Some(words.only()?.into())),
                        ("plugin_id", given("plugin")),
                    ],
                    Voice::Spoken,
                ),
                ("plugin", "pane open") if is_bare && words.has_only(&OPENING) => (
                    "plugin.pane.open".to_owned(),
                    vec![
                        ("plugin_id", Some(given("plugin")?)),
                        ("entrypoint", Some(given("entrypoint")?)),
                        ("placement", given("placement")),
                        ("workspace_id", given("workspace")),
                        ("target_pane_id", given("target-pane")),
                        ("direction", given("direction")),
                        ("cwd", given("cwd")),
                        ("env", Some(words.variables()?)),
                        ("focus", Some(words.option("no-focus").is_none().into())),
                    ],
                    Voice::Spoken,
                ),
                ("plugin", "pane focus" | "pane close") if words.has_only(&[]) => (
                    format!("plugin.{}", verb.replace(' ', ".")),
                    vec![("pane_id", Some(words.only()?.into()))],
                    Voice::Spoken,
                ),
                _ => return None,
            };
        let given = params.into_iter();
        let given = given.filter_map(|(name, value)| Some((name.to_owned(), value?)));
        Some(Order {
            method,
            params: given.collect(),
            voice,
        })
    }

    fn id(&self) -> String {
        format!("cli:{}", self.method.replace('.', ":"))
    }

    /// 既定の道には落とさない。普段の herdr に着いてしまう。
    fn send(&self) -> Result<Value, String> {
        let socket = env::var_os("HERDR_SOCKET_PATH").filter(|path| !path.is_empty());
        let socket =
            socket.ok_or("HERDR_SOCKET_PATH がありません。DivTerm のペインの中で使います")?;
        let text = |error: std::io::Error| format!("DivTerm のサーバーが答えません：{error}");
        let mut stream = UnixStream::connect(socket).map_err(text)?;
        stream.set_read_timeout(Some(ANSWER_WAIT)).map_err(text)?;
        let request = json!({"id": self.id(), "method": self.method, "params": self.params});
        stream
            .write_all(format!("{request}\n").as_bytes())
            .map_err(text)?;
        let mut line = String::new();
        BufReader::new(stream).read_line(&mut line).map_err(text)?;
        serde_json::from_str(&line)
            .map_err(|_| "DivTerm のサーバーが、答える前に切りました".to_owned())
    }
}
