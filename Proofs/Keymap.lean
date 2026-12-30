/-! キーの行き先の決まり。`mac/Sources/Step/Keymap.swift` の `resolve` と、同じ形に書く。
キーと操作は、番号で表す。Cmd を含むキーかどうかは、`cmd` で見分ける。 -/

namespace Keymap

structure Binding where
  lead : Option Nat
  key : Nat
  action : Nat

inductive Resolution where
  | action : Nat → Resolution
  | pass
  | ignore
  | lead : Nat → Resolution
deriving DecidableEq

/-- 候補を順に見て、初めに当たった割り当ての操作。 -/
def find (bindings : List Binding) (strokes : List Nat) (lead : Option Nat) : Option Nat :=
  (strokes.filterMap fun stroke =>
    bindings.find? fun b => b.lead == lead && b.key == stroke).head?.map (·.action)

/-- `passed` は、今の `vn` のペインで、中に渡すキー。普通のペインでは空。 -/
def resolve (bindings : List Binding) (cmd : Nat → Bool) (passed strokes : List Nat) :
    Option Nat → Resolution
  | none =>
      if strokes.any passed.contains then .pass
      else match find bindings strokes none with
        | some action => .action action
        | none =>
            match (strokes.filter fun s => bindings.any fun b => b.lead == some s).head? with
            | some stroke => .lead stroke
            | none => .pass
  | some lead =>
      if strokes.contains lead then .pass
      else match find bindings strokes (some lead) with
        | some action => .action action
        | none =>
            if strokes.any passed.contains then .ignore
            else match find bindings (strokes.filter cmd) none with
              | some action => .action action
              | none => .ignore

/-- `vn` に渡すキーは、1 つ目のキーの後でなければ、いつも中に届く。アプリが取らない。 -/
theorem vim_keys_pass (bindings : List Binding) (cmd : Nat → Bool) (passed strokes : List Nat)
    (h : strokes.any passed.contains = true) :
    resolve bindings cmd passed strokes none = .pass := by
  simp only [resolve, h, ↓reduceIte]

/-- 1 つ目のキーの後は、同じキーをもう 1 度押した時だけ、中に届く。打ち間違いの字は入らない。 -/
theorem lead_never_leaks (bindings : List Binding) (cmd : Nat → Bool) (passed strokes : List Nat)
    (lead : Nat) (h : resolve bindings cmd passed strokes (some lead) = .pass) :
    strokes.contains lead = true := by
  by_cases c : lead ∈ strokes
  · simpa using c
  · by_cases v : strokes.any passed.contains = true <;>
    cases h1 : find bindings strokes (some lead) <;>
    cases h2 : find bindings (strokes.filter cmd) none <;>
    simp [resolve, c, v, h1, h2] at h

/-- 1 つ目のキーの後に、また待ちに入ることはない。2 つで必ず終わる。 -/
theorem lead_ends (bindings : List Binding) (cmd : Nat → Bool) (passed strokes : List Nat)
    (lead next : Nat) : resolve bindings cmd passed strokes (some lead) ≠ .lead next := by
  intro h
  by_cases c : lead ∈ strokes <;>
  by_cases v : strokes.any passed.contains = true <;>
  cases h1 : find bindings strokes (some lead) <;>
  cases h2 : find bindings (strokes.filter cmd) none <;>
  simp [resolve, c, v, h1, h2] at h

end Keymap
