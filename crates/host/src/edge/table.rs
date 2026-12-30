//! `gate`・`keys`・`notice` の、全部の入力と答えを 1 行ずつ出す。
//! Lean の写し（`Compare.lean`）と、字のまま同じになるはず。`tools/compare.py` が比べる。
#![allow(clippy::disallowed_types)]

use crate::step::{
    AskKind, Audience, Chair, Choice, Grant, Passage, Seat, Status, gate, keys, notice, relay, told,
};

const GRANTS: [(&str, Grant); 3] = [
    ("read", Grant::Read),
    ("type", Grant::Type),
    ("allow", Grant::Allow),
];
const KINDS: [(&str, AskKind); 3] = [
    ("permit", AskKind::Permit),
    ("question", AskKind::Question),
    ("plan", AskKind::Plan),
];
const CHOICES: [(&str, Choice); 2] = [("allow", Choice::Allow), ("deny", Choice::Deny)];
const STATUSES: [(&str, Status); 8] = [
    ("working", Status::Working),
    ("approval", Status::Approval),
    ("question", Status::Question),
    ("plan", Status::Plan),
    ("done", Status::Done),
    ("stopped", Status::Stopped),
    ("failed", Status::Failed),
    ("idle", Status::Idle),
];
const SEATS: [(&str, Seat); 2] = [("phone", Seat::Phone), ("desk", Seat::Desk)];
const AUDIENCES: [(&str, Audience); 2] = [("away", Audience::Away), ("present", Audience::Present)];

fn passage(passage: Passage) -> &'static str {
    match passage {
        Passage::Through => "through",
        Passage::Held => "held",
    }
}

pub fn print() {
    for (g, grant) in GRANTS {
        for (k, kind) in KINDS {
            for (c, choice) in CHOICES {
                println!("gate {g} {k} {c} {}", passage(gate(grant, kind, choice)));
            }
        }
    }
    for (g, grant) in GRANTS {
        println!("keys {g} {}", passage(keys(grant)));
    }
    for (s, seat) in SEATS {
        println!("relay {s} {}", passage(relay(seat)));
    }
    for (b, before) in STATUSES {
        for (a, after) in STATUSES {
            for (u, audience) in AUDIENCES {
                let said = notice(before, after, audience).map_or("quiet", |_| "send");
                println!("notice {b} {a} {u} {said}");
            }
        }
    }
    for (a, after) in STATUSES {
        for (c, chair) in [("taken", Chair::Taken), ("empty", Chair::Empty)] {
            if let Some(waiting) = notice(Status::Idle, after, Audience::Away) {
                let said = match told(waiting, chair) {
                    Passage::Through => "through",
                    Passage::Held => "held",
                };
                println!("told {a} {c} {said}");
            }
        }
    }
}
