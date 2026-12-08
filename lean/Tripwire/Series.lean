/-!
# Series settlement (specification sections 8.2 to 8.5)

A hand-written model of how a series resolves. It abstracts each claim to
what matters for settlement: whether it is still pending, and how many new
listed outputs it marks when it finalises.

* `marked`    distinct listed outputs proven spent so far
* `pending`   claims that are Committed, Open or Failed (not yet terminal)
* `closed`    the commit deadline has passed
* `status`    Live, Resolved YES or Resolved NO
-/
namespace Tripwire

inductive Status | live | yes | no
deriving Repr, DecidableEq

structure Series where
  threshold : Nat
  marked : Nat
  pending : Nat
  closed : Bool
  status : Status
deriving Repr, DecidableEq

/-- The events that can change a series. -/
inductive Event
  | commit            -- a claim is committed (before the deadline, or as a retry)
  | lapse             -- a committed claim is never opened
  | finalizeOk (m : Nat)  -- a claim finalises and marks `m` new distinct outputs
  | expire            -- a failed claim's retry window passes
  | close             -- the commit deadline passes
  | resolveNo         -- someone asks for NO
deriving Repr

namespace Series

def init (threshold : Nat) : Series := ⟨threshold, 0, 0, false, .live⟩

/-- One step. Events that are not allowed leave the series unchanged. -/
def step (s : Series) : Event → Series
  | .commit =>
      if s.status = .live then { s with pending := s.pending + 1 } else s
  | .lapse =>
      if s.status = .live ∧ 0 < s.pending then { s with pending := s.pending - 1 } else s
  | .finalizeOk m =>
      if s.status = .live ∧ 0 < s.pending then
        let marked := s.marked + m
        if s.threshold ≤ marked then
          { s with marked := marked, pending := 0, status := .yes }
        else
          { s with marked := marked, pending := s.pending - 1 }
      else s
  | .expire =>
      if s.status = .live ∧ 0 < s.pending then { s with pending := s.pending - 1 } else s
  | .close => { s with closed := true }
  | .resolveNo =>
      if s.status = .live ∧ s.closed = true ∧ s.pending = 0 then { s with status := .no } else s

def run (s : Series) : List Event → Series
  | [] => s
  | e :: es => (s.step e).run es

/-- What must hold of every reachable series. -/
def Inv (s : Series) : Prop :=
  0 < s.threshold ∧
  (s.status = .yes → s.threshold ≤ s.marked) ∧
  (s.status ≠ .yes → s.marked < s.threshold) ∧
  (s.status = .no → s.pending = 0 ∧ s.closed = true)

theorem inv_init {t : Nat} (ht : 0 < t) : Inv (init t) := by
  simp [Inv, init, ht]

theorem inv_step {s : Series} (e : Event) (h : Inv s) : Inv (s.step e) := by
  obtain ⟨h0, hy, hn, hno⟩ := h
  cases e <;> simp only [step] <;> repeat' split
  all_goals (unfold Inv; simp_all)
  all_goals (try omega)

theorem inv_run {s : Series} (es : List Event) (h : Inv s) : Inv (s.run es) := by
  induction es generalizing s with
  | nil => exact h
  | cons e es ih => exact ih (inv_step e h)

/-- **YES is final.** No event changes a series that has resolved YES. -/
theorem yes_absorbing (s : Series) (e : Event) (h : s.status = .yes) :
    (s.step e).status = .yes := by
  cases e <;> simp [step, h]

/-- **NO is final.** -/
theorem no_absorbing (s : Series) (e : Event) (h : s.status = .no) :
    (s.step e).status = .no := by
  cases e <;> simp [step, h]

/-- **NO cannot be reached while any claim is pending, or before the deadline.** -/
theorem resolveNo_blocked (s : Series) (h : 0 < s.pending ∨ s.closed = false) :
    (s.step .resolveNo).status = s.status := by
  simp only [step]
  split
  · rename_i hl
    rcases h with h | h
    · omega
    · simp [hl.2.1] at h
  · rfl

/-- **Every reachable YES met the threshold, and every reachable NO did not.**
A series cannot pay YES on fewer proven outputs than its threshold, and cannot
pay NO once the threshold has been proven. -/
theorem outcome_sound {t : Nat} (ht : 0 < t) (es : List Event) :
    let s := (init t).run es
    (s.status = .yes → t ≤ s.marked) ∧ (s.status = .no → s.marked < t) := by
  have hinv := inv_run es (inv_init ht)
  have hthr : ∀ (s : Series) (es : List Event), (s.run es).threshold = s.threshold := by
    intro s es
    induction es generalizing s with
    | nil => rfl
    | cons e es ih =>
        have : (s.step e).threshold = s.threshold := by
          cases e <;> simp only [step] <;> repeat' split
          all_goals rfl
        simpa [run, this] using ih (s.step e)
  have ht' : ((init t).run es).threshold = t := by simpa [init] using hthr (init t) es
  obtain ⟨_, hy, hn, _⟩ := hinv
  refine ⟨fun h => ?_, fun h => ?_⟩
  · have := hy h; omega
  · have := hn (by simp [h]); omega

end Series
end Tripwire
