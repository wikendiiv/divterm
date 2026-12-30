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
inductive Seat where
  | phone
  | desk
deriving DecidableEq

/-- herdr の道具への答えを、通すか。 -/
def relay : Seat → Passage
  | .desk => .through
  | .phone => .held

/-- 道具に答えられるのは、PC のアプリだけ。iPhone は、道具をだませない。 -/
theorem only_desk_replies (seat : Seat) : relay seat = .through → seat = .desk := by
  cases seat <;> simp [relay]

def keys : Grant → Passage
  | .type => .through
  | .allow => .through
  | .read => .held

/-- 見るだけの iPhone は、端末に打てない。 -/
theorem reader_keys_nothing (grant : Grant) :
    keys grant = .through → grant ≠ .read := by
  cases grant <;> simp [keys]

inductive Status where
  | working | approval | question | plan | done | stopped | failed | idle
deriving DecidableEq

/-- つながっている iPhone が、あるか。 -/
inductive Audience where
  | away
  | present
deriving DecidableEq

def waits : Status → Bool
  | .approval => true
  | .question => true
  | .plan => true
  | _ => false

/-- 通知を送るか。`step.rs` の `notice` と同じ形。 -/
def notice (before after : Status) (audience : Audience) : Bool :=
  waits after && decide (before ≠ after) && decide (audience = .away)

/-- 通知は、人の答えを待つ時だけ。 -/
theorem notice_only_when_waiting (before after : Status) (audience : Audience) :
    notice before after audience = true → waits after = true := by
  cases before <;> cases after <;> cases audience <;> simp [notice, waits]

/-- iPhone がつながっている間は、通知しない。 -/
theorem quiet_when_present (before after : Status) :
    notice before after .present = false := by
  simp [notice]

/-- 同じ様子のままなら、くり返さない。 -/
theorem no_repeat (status : Status) (audience : Audience) :
    notice status status audience = false := by
  simp [notice]

end Host
