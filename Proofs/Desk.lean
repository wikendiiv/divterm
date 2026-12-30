/-! ペインの並び（分割の木）の決まり。`mac/Sources/Step/Desk.swift` の `Tree` と、同じ形に書く。 -/

namespace Desk

inductive Axis where
  | side
  | stack
deriving DecidableEq

/-- 葉はペイン。枝は、2 つに分けた所。 -/
inductive Tree where
  | leaf : Nat → Tree
  | split : Axis → Nat → Tree → Tree → Tree

def leaves : Tree → List Nat
  | .leaf name => [name]
  | .split _ _ first second => leaves first ++ leaves second

/-- `at` のペインを 2 つに分け、後ろに `new` を置く。 -/
def splitting (axis : Axis) (target new : Nat) : Tree → Tree
  | .leaf name => if name = target then .split axis 50 (.leaf name) (.leaf new) else .leaf name
  | .split other share first second =>
      .split other share (splitting axis target new first) (splitting axis target new second)

/-- ペインを取り除く。最後の 1 枚なら、木ごとなくなる。 -/
def removing (target : Nat) : Tree → Option Tree
  | .leaf name => if name = target then none else some (.leaf name)
  | .split axis share first second =>
      match removing target first, removing target second with
      | some a, some b => some (.split axis share a b)
      | some a, none => some a
      | none, some b => some b
      | none, none => none

def leavesOf : Option Tree → List Nat
  | none => []
  | some tree => leaves tree

/-- 分けても、前からあるペインは 1 枚もなくならない。 -/
theorem split_keeps (axis : Axis) (target new name : Nat) (tree : Tree) :
    name ∈ leaves tree → name ∈ leaves (splitting axis target new tree) := by
  induction tree with
  | leaf found =>
    intro h
    simp only [splitting]
    split <;> simp_all [leaves]
  | split other share first second ih1 ih2 =>
    intro h
    simp only [leaves, List.mem_append] at h
    simp only [splitting, leaves, List.mem_append]
    cases h with
    | inl h => exact Or.inl (ih1 h)
    | inr h => exact Or.inr (ih2 h)

/-- 分けた先のペインがあれば、新しいペインが入る。 -/
theorem split_adds (axis : Axis) (target new : Nat) (tree : Tree) :
    target ∈ leaves tree → new ∈ leaves (splitting axis target new tree) := by
  induction tree with
  | leaf found =>
    intro h
    simp only [leaves, List.mem_singleton] at h
    simp [splitting, leaves, h]
  | split other share first second ih1 ih2 =>
    intro h
    simp only [leaves, List.mem_append] at h
    simp only [splitting, leaves, List.mem_append]
    cases h with
    | inl h => exact Or.inl (ih1 h)
    | inr h => exact Or.inr (ih2 h)

/-- 取り除いた後に残るのは、ちょうど、そのペイン以外。 -/
theorem remove_exact (target : Nat) (tree : Tree) :
    leavesOf (removing target tree) = (leaves tree).filter (· ≠ target) := by
  induction tree with
  | leaf found =>
    simp only [removing]
    split <;> simp_all [leavesOf, leaves]
  | split axis share first second ih1 ih2 =>
    simp only [removing, leaves, List.filter_append]
    rw [← ih1, ← ih2]
    cases removing target first <;> cases removing target second <;> simp [leavesOf, leaves]

/-- ペインの場所。区間は、整数で持つ。 -/
structure Area where
  left : Nat
  right : Nat
  top : Nat
  bottom : Nat

def cutAcross (area : Area) (share : Nat) : Area × Area :=
  let at_ := area.left + (area.right - area.left) * share / 100
  ({ area with right := at_ }, { area with left := at_ })

def cutDown (area : Area) (share : Nat) : Area × Area :=
  let at_ := area.top + (area.bottom - area.top) * share / 100
  ({ area with bottom := at_ }, { area with top := at_ })

/-- ペインごとの場所。 -/
def areas : Tree → Area → List (Nat × Area)
  | .leaf name, area => [(name, area)]
  | .split .side share first second, area =>
      areas first (cutAcross area share).1 ++ areas second (cutAcross area share).2
  | .split .stack share first second, area =>
      areas first (cutDown area share).1 ++ areas second (cutDown area share).2

/-- 場所を割り当てるのは、木の中のペインに、ちょうど 1 つずつ。 -/
theorem areas_are_leaves (tree : Tree) (area : Area) :
    (areas tree area).map (·.1) = leaves tree := by
  induction tree generalizing area with
  | leaf found => simp [areas, leaves]
  | split axis share first second ih1 ih2 =>
    cases axis <;> simp [areas, leaves, ih1, ih2]

/-- 隣は、場所の並びから、条件に合う最初のものを選ぶ。 -/
def neighbor (touches : Area → Bool) (tree : Tree) (area : Area) : Option Nat :=
  ((areas tree area).find? (fun each => touches each.2)).map (·.1)

/-- 隣として選ぶのは、いつも、木の中のペイン。 -/
theorem neighbor_is_leaf (touches : Area → Bool) (tree : Tree) (area : Area) (name : Nat) :
    neighbor touches tree area = some name → name ∈ leaves tree := by
  intro h
  simp only [neighbor, Option.map_eq_some_iff] at h
  obtain ⟨found, hfound, hname⟩ := h
  have hmem := List.mem_of_find?_eq_some hfound
  rw [← areas_are_leaves tree area, ← hname]
  exact List.mem_map_of_mem hmem

/-- この向きに分けた所の中に、`target` がある。 -/
def covers (axis : Axis) (target : Nat) : Tree → Bool
  | .leaf _ => false
  | .split other _ first second =>
      (other = axis && decide (target ∈ leaves first ++ leaves second))
        || covers axis target first || covers axis target second

/-- `target` をいちばん近くで囲む境目を、動かす。 -/
def resizing (axis : Axis) (target : Nat) (moved : Nat → Nat) : Tree → Tree
  | .leaf name => .leaf name
  | .split other share first second =>
      if other = axis ∧ target ∈ leaves first ++ leaves second
          ∧ covers axis target first = false ∧ covers axis target second = false then
        .split other (moved share) first second
      else
        .split other share (resizing axis target moved first) (resizing axis target moved second)

/-- 大きさを変えても、ペインは増えも減りもせず、並びも変わらない。 -/
theorem resize_keeps (axis : Axis) (target : Nat) (moved : Nat → Nat) (tree : Tree) :
    leaves (resizing axis target moved tree) = leaves tree := by
  induction tree with
  | leaf found => simp [resizing]
  | split other share first second ih1 ih2 =>
    simp only [resizing]
    split <;> simp [leaves, ih1, ih2]

end Desk
