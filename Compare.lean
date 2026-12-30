import Proofs.Host

/-! `gate`・`keys`・`notice` の、全部の入力と答えを 1 行ずつ出す。
Rust の `divterm-next table` と、字のまま同じになるはず（`tools/compare.py` が比べる）。 -/

open Host

def grants : List (String × Grant) := [("read", .read), ("type", .type), ("allow", .allow)]
def kinds : List (String × AskKind) := [("permit", .permit), ("question", .question), ("plan", .plan)]
def choices : List (String × Choice) := [("allow", .allow), ("deny", .deny)]
def statuses : List (String × Status) :=
  [("working", .working), ("approval", .approval), ("question", .question), ("plan", .plan),
   ("done", .done), ("stopped", .stopped), ("failed", .failed), ("idle", .idle)]
def seats : List (String × Seat) := [("phone", .phone), ("desk", .desk)]
def audiences : List (String × Audience) := [("away", .away), ("present", .present)]

def passage : Passage → String
  | .through => "through"
  | .held => "held"

def main : IO Unit := do
  for (g, grant) in grants do
    for (k, kind) in kinds do
      for (c, choice) in choices do
        IO.println s!"gate {g} {k} {c} {passage (gate grant kind choice)}"
  for (g, grant) in grants do
    IO.println s!"keys {g} {passage (keys grant)}"
  for (s, seat) in seats do
    IO.println s!"relay {s} {passage (relay seat)}"
  for (b, before) in statuses do
    for (a, after) in statuses do
      for (u, audience) in audiences do
        IO.println s!"notice {b} {a} {u} {if notice before after audience then "send" else "quiet"}"
  for (a, after) in statuses do
    for (c, seat) in [("taken", Chair.taken), ("empty", Chair.empty)] do
      if waits after then
        IO.println s!"told {a} {c} {if told after seat then "through" else "held"}"
