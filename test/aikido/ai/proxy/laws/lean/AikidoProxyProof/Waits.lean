module

public import AikidoProxyProof.Selection

@[expose] public section

set_option maxHeartbeats 4000000
set_option maxRecDepth 8192

namespace AikidoProxyProof
open Lynx

 def integer_option : Option Int → Term
  | none => .atom "nil"
  | some value => .integer value

 theorem minimum_integer (left right : Int) :
    Erlang.erlang.«min/2» (.integer left) (.integer right) = .ok (.integer (min left right)) := by
  by_cases le : left ≤ right
  · have not_gt : ¬right < left := by omega
    simp [Erlang.erlang.«min/2», Ordering.isLE_iff_ne_gt, Int.compare_eq_gt, not_gt, Int.min_eq_left le]
  · have gt : right < left := by omega
    simp [Erlang.erlang.«min/2», Ordering.isLE_iff_ne_gt, Int.compare_eq_gt, gt, Int.min_eq_right (Int.le_of_lt gt)]

 theorem earliest_wait_is_defined_and_bounded (candidates : List CandidateFields) (now deadline : Int)
    (earliest : Option Int) (bounded : ∀ value, earliest = some value → now < value ∧ value < deadline) :
    ∃ next : Option Int,
      Elixir.Aikido.AI.Proxy.Routing.«earliest_wait/4» (encoded_candidates candidates)
        (.integer now) (.integer deadline) (integer_option earliest) = .ok (integer_option next) ∧
      (∀ value, next = some value → now < value ∧ value < deadline) := by
  induction candidates generalizing earliest with
  | nil => exact ⟨earliest, rfl, bounded⟩
  | cons first tail ih =>
    cases first with
    | mk id enabled compatible cutoff =>
      cases enabled with
      | false =>
        obtain ⟨next, reduced, bounds⟩ := ih earliest bounded
        refine ⟨next, ?_, bounds⟩
        simpa [Elixir.Aikido.AI.Proxy.Routing.«earliest_wait/4», encoded_candidates,
          CandidateFields.encoded, boolean_term] using reduced
      | true =>
        cases compatible with
        | false =>
          obtain ⟨next, reduced, bounds⟩ := ih earliest bounded
          refine ⟨next, ?_, bounds⟩
          simpa [Elixir.Aikido.AI.Proxy.Routing.«earliest_wait/4», encoded_candidates,
            CandidateFields.encoded, boolean_term] using reduced
        | true =>
          by_cases after_now : now < cutoff
          · by_cases before_deadline : cutoff < deadline
            · cases earliest with
              | none =>
                have accepted : ∀ value, some cutoff = some value → now < value ∧ value < deadline := by
                  intro value equal
                  cases equal
                  exact ⟨after_now, before_deadline⟩
                obtain ⟨next, reduced, bounds⟩ := ih (some cutoff) accepted
                refine ⟨next, ?_, bounds⟩
                simpa [Elixir.Aikido.AI.Proxy.Routing.«earliest_wait/4», encoded_candidates,
                  CandidateFields.encoded, boolean_term, integer_option, Erlang.erlang.«>/2», Erlang.erlang.«</2»,
                  Erlang.erlang.«==/2», Ordering.isGT_iff_eq_gt, Ordering.isLT_iff_eq_lt,
                  Int.compare_eq_gt, Int.compare_eq_lt, after_now, before_deadline] using reduced
              | some old =>
                have old_bounds := bounded old rfl
                have accepted : ∀ value, some (min cutoff old) = some value → now < value ∧ value < deadline := by
                  intro value equal
                  cases equal
                  exact ⟨Int.lt_min.mpr ⟨after_now, old_bounds.1⟩, Int.lt_of_le_of_lt (Int.min_le_left _ _) before_deadline⟩
                obtain ⟨next, reduced, bounds⟩ := ih (some (min cutoff old)) accepted
                refine ⟨next, ?_, bounds⟩
                simpa [Elixir.Aikido.AI.Proxy.Routing.«earliest_wait/4», encoded_candidates,
                  CandidateFields.encoded, boolean_term, integer_option, Erlang.erlang.«>/2», Erlang.erlang.«</2»,
                  Erlang.erlang.«==/2», minimum_integer, Ordering.isGT_iff_eq_gt, Ordering.isLT_iff_eq_lt,
                  Int.compare_eq_gt, Int.compare_eq_lt, after_now, before_deadline] using reduced
            · obtain ⟨next, reduced, bounds⟩ := ih earliest bounded
              refine ⟨next, ?_, bounds⟩
              simpa [Elixir.Aikido.AI.Proxy.Routing.«earliest_wait/4», encoded_candidates,
                CandidateFields.encoded, boolean_term, Erlang.erlang.«>/2», Erlang.erlang.«</2»,
                Ordering.isGT_iff_eq_gt, Ordering.isLT_iff_eq_lt, Int.compare_eq_gt, Int.compare_eq_lt,
                after_now, before_deadline] using reduced
          · obtain ⟨next, reduced, bounds⟩ := ih earliest bounded
            refine ⟨next, ?_, bounds⟩
            simpa [Elixir.Aikido.AI.Proxy.Routing.«earliest_wait/4», encoded_candidates,
              CandidateFields.encoded, boolean_term, Erlang.erlang.«>/2»,
              Ordering.isGT_iff_eq_gt, Int.compare_eq_gt, after_now] using reduced

end AikidoProxyProof
