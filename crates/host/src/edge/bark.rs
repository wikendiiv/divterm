//! Bark に 1 通を送る。暗号をかけ、会話の文は入れない。鍵を、引数・環境変数・誤りの文に出さない。
#![allow(clippy::disallowed_types, unsafe_code)]

use std::ffi::c_void;
use std::fs;
use std::io::{self, Read, Write};
use std::process::{Command, Stdio};
use std::time::Duration;

use base64::Engine;
use base64::engine::general_purpose::STANDARD;
use serde_json::json;

use super::place;
use crate::prim::Word;
use crate::step::{Passage, Waiting, chair, told};

const CURL: &str = "/usr/bin/curl";
const OFFICIAL: &str = "https://api.day.app";
/// 長さが違うと、暗号にしても、許可と質問の見分けが付く。
const WHOLE: usize = 240;
const BLOCK: usize = 16;
const KEY_LENGTH: usize = 32;
const LONGEST_DEVICE: usize = 128;
const SECONDS: &str = "20";

struct Bark {
    device: String,
    key: String,
    server: String,
}

fn is_device(device: &str) -> bool {
    let is_plain = |byte: u8| byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'_');
    (1..=LONGEST_DEVICE).contains(&device.len()) && device.bytes().all(is_plain)
}

/// `curl` の指図の中に書くので、引用符も `@` も通さない。暗号にしない `http` は、この Mac の中だけ。
fn is_server(server: &str) -> bool {
    let is_plain = |c: char| c.is_ascii_alphanumeric() || ".-_~:/%".contains(c);
    let Some((scheme, rest)) = server.split_once("://") else {
        return false;
    };
    let host = rest.split('/').next().unwrap_or_default();
    let (name, port) = host.split_once(':').unwrap_or((host, ""));
    let is_allowed = scheme == "https" || (scheme == "http" && name == "127.0.0.1");
    is_allowed
        && !name.is_empty()
        && port.bytes().all(|byte| byte.is_ascii_digit())
        && rest.chars().all(is_plain)
}

fn letters(count: usize) -> io::Result<String> {
    const ALPHABET: &[u8; 62] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";
    let mut random = fs::File::open("/dev/urandom")?;
    let mut found = String::with_capacity(count);
    while found.len() < count {
        let mut bytes = [0u8; 64];
        random.read_exact(&mut bytes)?;
        // 割り切れない端を使うと、前のほうの文字が出やすくなる
        let fair = bytes.iter().filter(|byte| **byte < 248);
        let fair = fair.filter_map(|byte| {
            ALPHABET
                .get(usize::from(byte % 62))
                .copied()
                .map(char::from)
        });
        found.extend(fair.take(count - found.len()));
    }
    Ok(found)
}

impl Bark {
    /// 設定がなければ、送らない。持ち主が `notify setup` をした時だけ、ある。
    fn find() -> Option<Bark> {
        let text = fs::read_to_string(place::bark().ok()?).ok()?;
        let value = |name: &str| {
            let mut lines = text.lines().filter_map(|line| line.split_once('='));
            lines
                .find(|(each, _)| each.trim() == name)
                .map(|(_, value)| value.trim().to_owned())
        };
        let device = value("device").filter(|device| is_device(device))?;
        let key = value("key").filter(|key| key.len() == KEY_LENGTH)?;
        let server = value("server").unwrap_or_else(|| OFFICIAL.to_owned());
        is_server(&server).then_some(Bark {
            device,
            key,
            server,
        })
    }

    fn write(&self) -> io::Result<()> {
        let server = if self.server == OFFICIAL {
            String::new()
        } else {
            format!("server = {}\n", self.server)
        };
        place::write_private(
            &place::bark()?,
            &format!("device = {}\nkey = {}\n{server}", self.device, self.key),
        )
    }

    /// `curl` に、標準入力から渡す指図。引数に書くと、`ps` で見える。
    fn curl_order(&self, words: &str) -> io::Result<String> {
        let mut plain = json!({"title": "DivTerm", "body": words}).to_string();
        let room = WHOLE
            .checked_sub(plain.len())
            .ok_or(io::ErrorKind::InvalidInput)?;
        plain.extend(std::iter::repeat_n(' ', room));
        // Bark のアプリは、iv を文字の数で確かめる
        let iv = letters(BLOCK)?;
        let sealed = seal(self.key.as_bytes(), iv.as_bytes(), plain.as_bytes())?;
        let body =
            json!({"device_key": self.device, "ciphertext": STANDARD.encode(sealed), "iv": iv});
        let scheme = self.server.split(':').next().unwrap_or_default();
        let lines = [
            ("url", format!("{}/push", self.server.trim_end_matches('/'))),
            ("proto", format!("={scheme}")),
            ("header", "Content-Type: application/json".to_owned()),
            // 書かないと、curl の版が付く
            ("user-agent", String::new()),
            ("data-raw", body.to_string()),
            ("max-time", SECONDS.to_owned()),
            ("output", "/dev/null".to_owned()),
            ("write-out", "%{http_code}".to_owned()),
        ];
        let quoted = lines.map(|(name, value)| {
            let value = value.replace('\\', "\\\\").replace('"', "\\\"");
            format!("{name} = \"{value}\"\n")
        });
        Ok(format!("silent\ngloboff\n{}", quoted.concat()))
    }

    /// 返すのは、HTTP の番号。
    fn post(&self, words: &str) -> io::Result<String> {
        let order = self.curl_order(words)?;
        let mut curl = Command::new(CURL);
        curl.args(["-q", "-K", "-"]).env_clear().current_dir("/");
        curl.stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::null());
        let mut child = curl.spawn()?;
        if let Some(mut input) = child.stdin.take() {
            input.write_all(order.as_bytes())?;
        }
        let said = child.wait_with_output()?;
        Ok(String::from_utf8_lossy(&said.stdout).trim().to_owned())
    }
}

unsafe extern "C" {
    fn CCCrypt(
        operation: u32,
        algorithm: u32,
        options: u32,
        key: *const c_void,
        key_length: usize,
        iv: *const c_void,
        input: *const c_void,
        input_length: usize,
        output: *mut c_void,
        output_size: usize,
        written: *mut usize,
    ) -> i32;
}

/// AES-256-CBC、PKCS7。
fn seal(key: &[u8], iv: &[u8], plain: &[u8]) -> io::Result<Vec<u8>> {
    if key.len() != KEY_LENGTH || iv.len() != BLOCK {
        return Err(io::ErrorKind::InvalidInput.into());
    }
    let mut sealed = vec![0u8; plain.len() + BLOCK];
    let mut written = 0;
    // SAFETY: どの長さも、指す先の長さと同じ。key と iv の長さは、上で確かめた。
    let status = unsafe {
        CCCrypt(
            0,
            0,
            1,
            key.as_ptr().cast(),
            key.len(),
            iv.as_ptr().cast(),
            plain.as_ptr().cast(),
            plain.len(),
            sealed.as_mut_ptr().cast(),
            sealed.len(),
            &raw mut written,
        )
    };
    if status != 0 {
        return Err(io::Error::other("暗号をかけられません"));
    }
    sealed.truncate(written);
    Ok(sealed)
}

/// 待っていると知らせる。設定がなければ、何もしない。
pub fn notify(waiting: Waiting, folder: &Word) {
    let what = match waiting {
        Waiting::Permit => "許可を待っています",
        Waiting::Question => "質問に答えを待っています",
        Waiting::Plan => "計画の承認を待っています",
        Waiting::Reply => "終わりました。次の文を待っています",
    };
    if told(waiting, chair(idle())) == Passage::Held {
        return;
    }
    if let Some(bark) = Bark::find() {
        let _ = bark.post(&format!("{}：{what}", folder.text()));
    }
}

/// Mac のキーボードやマウスを、最後に触ってからの長さ。分からなければ、長く離れていると見る。
fn idle() -> Duration {
    let said = Command::new("/usr/sbin/ioreg")
        .args(["-c", "IOHIDSystem", "-d", "4"])
        .output()
        .ok()
        .map(|done| String::from_utf8_lossy(&done.stdout).into_owned());
    let nanos = said.as_deref().and_then(|text| {
        let line = text.lines().find(|line| line.contains("\"HIDIdleTime\""))?;
        line.rsplit('=').next()?.trim().parse::<u64>().ok()
    });
    nanos.map_or(Duration::MAX, Duration::from_nanos)
}

/// `notify setup <鍵>`・`notify test`・`notify off`。
pub fn order(rest: &[String]) -> io::Result<()> {
    let words: Vec<&str> = rest.iter().map(String::as_str).collect();
    match words.as_slice() {
        ["setup", device] if is_device(device) => {
            let former = Bark::find();
            let server = former.map_or_else(|| OFFICIAL.to_owned(), |former| former.server);
            let bark = Bark {
                device: (*device).to_owned(),
                key: letters(KEY_LENGTH)?,
                server,
            };
            bark.write()?;
            println!("Bark のアプリで、暗号を次のようにします（設定 › 推送加密／Encryption）。");
            println!("  Algorithm: AES256   Mode: CBC   Padding: pkcs7");
            println!("  Key: {}", bark.key);
            println!("  Iv:  何でもよい 16 字（毎回、こちらが決めて送ります）");
            println!("入れたら、divterm-next notify test で確かめます。");
            Ok(())
        }
        ["test"] => {
            let bark = Bark::find()
                .ok_or_else(|| io::Error::other("先に notify setup <Bark の鍵> をします"))?;
            let code = bark.post("試しの 1 通です")?;
            println!("送りました（HTTP {code}）");
            Ok(())
        }
        ["off"] => {
            let _ = fs::remove_file(place::bark()?);
            println!("知らせるのを、やめました。");
            Ok(())
        }
        _ => Err(io::Error::other(
            "notify setup <Bark の鍵>｜notify test｜notify off",
        )),
    }
}
