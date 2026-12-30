/-! ペインの並び（分割の木）の決まり。`mac/Sources/Step/Desk.swift` の `Tree` と、同じ形に書く。 -/

namespace Desk

inductive Axis where
  | side
  | stack
deriving DecidableEq

/-- 葉はペイン。枝は、2 つに分けた所。 -/
inductive Tree where
  | leaf : Nat → Tree
  | split : Axis → Tree → Tree → Tree

def leaves : Tree → List Nat
  | .leaf name => [name]
  | .split _ first second => leaves first ++ leaves second

/-- `at` のペインを 2 つに分け、後ろに `new` を置く。 -/
def splitting (axis : Axis) (target new : Nat) : Tree → Tree
  | .leaf name => if name = target then .split axis (.leaf name) (.leaf new) else .leaf name
  | .split other first second =>
      .split other (splitting axis target new first) (splitting axis target new second)

/-- ペインを取り除く。最後の 1 枚なら、木ごとなくなる。 -/
def removing (target : Nat) : Tree → Option Tree
  | .leaf name => if name = target then none else some (.leaf name)
  | .split axis first second =>
      match removing target first, removing target second with
      | some a, some b => some (.split axis a b)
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
  | split other first second ih1 ih2 =>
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
  | split other first second ih1 ih2 =>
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
  | split axis first second ih1 ih2 =>
    simp only [removing, leaves, List.filter_append]
    rw [← ih1, ← ih2]
    cases removing target first <;> cases removing target second <;> simp [leavesOf, leaves]

end Desk
