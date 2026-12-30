/-! 回を止める遷移の決まり。`crates/core/src/step.rs` の `step` と、同じ形に書く。 -/

namespace Turn

structure Turn where
  talk : Nat
  number : Nat
deriving DecidableEq

inductive State where
  | idle
  | busy (turn : Turn)
  | stopping (turn : Turn)

inductive Event where
  | began (turn : Turn)
  | ended (turn : Turn)
  | stop (turn : Turn)

inductive Order where
  | nothing
  | abort (turn : Turn)

def step : State → Event → State × Order
  | _, .began turn => (.busy turn, .nothing)
  | .busy now, .stop seen => if now = seen then (.stopping now, .abort now) else (.busy now, .nothing)
  | .busy now, .ended turn => if now = turn then (.idle, .nothing) else (.busy now, .nothing)
  | .stopping now, .ended turn => if now = turn then (.idle, .nothing) else (.stopping now, .nothing)
  | .idle, _ => (.idle, .nothing)
  | .stopping now, .stop _ => (.stopping now, .nothing)

/-- 止めるのは、今動いていて、人が見ていた回だけ。 -/
theorem stops_only_seen (state : State) (event : Event) (turn : Turn) :
    (step state event).2 = .abort turn → state = .busy turn ∧ event = .stop turn := by
  cases state <;> cases event <;> simp only [step] <;> (try split) <;> simp_all

/-- 2 度押しても、止める頼みは 1 度だけ。 -/
theorem stops_once (turn seen : Turn) :
    (step (step (.busy turn) (.stop turn)).1 (.stop seen)).2 = .nothing := by
  simp [step]

end Turn
