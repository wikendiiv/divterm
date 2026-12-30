//! iPhone に渡す合言葉と、QR。
#![allow(clippy::disallowed_types)]

use std::fs;
use std::io::{self, Read};

use qrcode::QrCode;
use qrcode::render::unicode::Dense1x2;

use super::{place, wire};
use crate::step::Grant;

const TOKEN_BYTES: usize = 32;

fn fresh_token() -> io::Result<String> {
    let mut bytes = [0u8; TOKEN_BYTES];
    fs::File::open("/dev/urandom")?.read_exact(&mut bytes)?;
    Ok(bytes.iter().map(|byte| format!("{byte:02x}")).collect())
}

/// 合言葉から、その iPhone に許したことを引く。
pub fn grant_of(token: &str) -> Option<Grant> {
    let known = fs::read_to_string(place::tokens().ok()?).ok()?;
    known.lines().find_map(|line| {
        let (found, grant) = line.split_once(' ')?;
        (found == token && !token.is_empty())
            .then(|| wire::grant_of(grant))
            .flatten()
    })
}

/// 新しい合言葉を作り、つなぐ先と一緒に QR にして出す。
pub fn show(grant: Grant) -> io::Result<()> {
    let address = fs::read_to_string(place::address()?)?;
    let token = fresh_token()?;
    place::append_private(
        &place::tokens()?,
        &format!("{token} {}\n", wire::grant_word(grant)),
    )?;
    let link = format!("divterm://{}/{token}", address.trim());
    let code = QrCode::new(link.as_bytes()).map_err(io::Error::other)?;
    println!("{}", code.render::<Dense1x2>().quiet_zone(true).build());
    println!(
        "iPhone の DivTerm で読んでください。できること：{}",
        wire::grant_word(grant)
    );
    println!("読めない時は、アプリに貼る：{link}");
    Ok(())
}
