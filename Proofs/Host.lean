/-! 確認への答えを通すかの決まり。`crates/host/src/step.rs` の `gate` と、同じ形に書く。 -/

namespace Host

inductive Grant where
  | read
  | type
  | allow
deriving DecidableEq

inductive AskKind where
  | permit
  | question
  | plan
deriving DecidableEq

inductive Choice where
  | allow
  | deny
deriving DecidableEq

inductive Passage where
  | through
  | held
deriving DecidableEq

def gate : Grant → AskKind → Choice → Passage
  | .type, _, .deny => .through
  | .allow, _, .deny => .through
  | .type, .question, .allow => .through
  | .allow, _, .allow => .through
  | .read, _, _ => .held
  | .type, .permit, .allow => .held
  | .type, .plan, .allow => .held

/-- 許可と計画を「許す」が通るのは、許す印の付いた iPhone だけ。 -/
theorem allows_only_granted (grant : Grant) (kind : AskKind) :
    gate grant kind .allow = .through → kind ≠ .question → grant = .allow := by
  cases grant <;> cases kind <;> simp [gate]

/-- 見るだけの iPhone からは、何も通らない。 -/
theorem reader_sends_nothing (kind : AskKind) (choice : Choice) :
    gate .read kind choice = .held := by
  cases kind <;> cases choice <;> rfl

/-- 打てる iPhone は、いつでも断れる。 -/
theorem can_always_deny (grant : Grant) (kind : AskKind) :
    grant ≠ .read → gate grant kind .deny = .through := by
  cases grant <;> cases kind <;> simp [gate]

/-- 端末に打ってよいか。`step.rs` の `keys` と同じ形。 -/
def keys : Grant → Passage
  | .type => .through
  | .allow => .through
  | .read => .held

/-- 見るだけの iPhone は、端末に打てない。 -/
theorem reader_keys_nothing (grant : Grant) :
    keys grant = .through → grant ≠ .read := by
  cases grant <;> simp [keys]

end Host
