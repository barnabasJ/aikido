module

public import AikidoProxyProof.Candidates

@[expose] public section

set_option maxHeartbeats 4000000
set_option maxRecDepth 8192

namespace AikidoProxyProof
open Lynx

 def CandidateFields.eligible (candidate : CandidateFields) (now : Int) : Bool :=
  candidate.enabled && candidate.compatible && decide (candidate.cutoff ≤ now)

 theorem selection_is_first_eligible_candidate (candidates : List CandidateFields) (now : Int) :
    Elixir.Aikido.AI.Proxy.Routing.«select/2» (encoded_candidates candidates) (.integer now) =
      .ok (match candidates.find? (fun candidate => candidate.eligible now) with
        | none => .atom "none"
        | some candidate => .tuple #[.atom "ok", .atom candidate.id]) := by
  induction candidates with
  | nil => rfl
  | cons first tail ih =>
    simp only [encoded_candidates, CandidateFields.eligible] at ih
    cases first with
    | mk id enabled compatible cutoff =>
      cases enabled <;> cases compatible <;> by_cases exceeded : now < cutoff
      all_goals
        have elapsed : (cutoff ≤ now) ↔ ¬now < cutoff := by omega
        simp [Elixir.Aikido.AI.Proxy.Routing.«select/2», Elixir.Aikido.AI.Proxy.Routing.«eligible?/4»,
          encoded_candidates, CandidateFields.encoded, CandidateFields.eligible, boolean_term,
          Erlang.erlang.«=</2», Ordering.isLE_iff_ne_gt, Int.compare_eq_gt, elapsed, exceeded, ih]

end AikidoProxyProof
