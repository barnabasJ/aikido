module

public import AikidoProxyProof.StateFinishing
public import AikidoProxyProof.StateReservation

@[expose] public section

set_option maxHeartbeats 4000000
set_option maxRecDepth 8192

namespace AikidoProxyProof
open Lynx

 def StateValues.belongs_to (state : StateValues) (targets : List TargetFields) : Prop :=
  ∀ ordinal id, state.pending = some (ordinal, id) → ∃ target ∈ targets, target.id = id

 def StateValues.preserves (next before : StateValues) : Prop :=
  next.request_id = before.request_id ∧ next.config_id = before.config_id ∧ next.deadline = before.deadline ∧
  (before.committed = true → next.committed = true) ∧ next.remaining ≤ before.remaining ∧ before.reservations ≤ next.reservations

 def framed_result (value : Except Exception Term) (before : StateValues) (targets : List TargetFields) (budget : Int) : Prop :=
  ∃ (next : StateValues) (fields : List (Term × Term)) (effects : List Term),
    value = .ok (.tuple #[.atom "ok", .map fields, Term.list effects]) ∧
    next.describes fields ∧ next.accounted budget ∧ next.belongs_to targets ∧ next.preserves before

 theorem described_candidates_are_defined (config_fields fields : List (Term × Term)) (state : StateValues)
    (targets : List TargetFields) (required : List Term) (described : state.describes fields) :
    ∃ candidates : List CandidateFields,
      Elixir.Aikido.AI.Proxy.Routing.«candidates/2» (planning_config config_fields targets required) (.map fields) =
        .ok (encoded_candidates candidates) ∧
      (∀ candidate ∈ candidates, ∃ target ∈ targets, target.id = candidate.id) := by
  obtain ⟨candidates, built, member, _⟩ := candidates_are_defined_and_configured state.ids targets required state.cooldowns
  rcases described with ⟨h0, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16⟩
  refine ⟨candidates, ?_, member⟩
  simpa [Elixir.Aikido.AI.Proxy.Routing.«candidates/2», planning_config, Term.getMapKeys,
    lookup_projection, h10, h11] using built

 theorem finishing_has_framed_result (fields : List (Term × Term)) (state : StateValues)
    (targets : List TargetFields) (budget : Int) (result : Term)
    (described : state.describes fields) (accounted : state.accounted budget) :
    framed_result (Elixir.Aikido.AI.Proxy.Routing.«finish/2» (.map fields) result) state targets budget := by
  obtain ⟨next, next_fields, finished, shape, accounting, deadline, committed, _, request, config, pending, _, remaining, reservations⟩ :=
    finish_preserves_described_accounting state fields result budget described accounted
  refine ⟨next, next_fields, [.tuple #[.atom "finish", result]], finished, shape, accounting, ?_, ?_⟩
  · simp [StateValues.belongs_to, pending]
  · exact ⟨request, config, deadline, by simp [committed], by omega, by omega⟩

 theorem described_wait_has_framed_result (config_fields fields : List (Term × Term)) (state : StateValues)
    (targets : List TargetFields) (required : List Term) (budget now : Int)
    (described : state.describes fields) (accounted : state.accounted budget) (owned : state.belongs_to targets) :
    framed_result (Elixir.Aikido.AI.Proxy.Routing.«plan_wait/3» (planning_config config_fields targets required)
      (.map fields) (.integer now)) state targets budget := by
  obtain ⟨candidates, built, _⟩ := described_candidates_are_defined config_fields fields state targets required described
  obtain ⟨cutoff, waited, bounds⟩ := earliest_wait_is_defined_and_bounded candidates now state.deadline none (by simp)
  simp only [integer_option] at waited
  have deadline := described.2.2.1
  have request := described.2.1
  cases cutoff with
  | none =>
    have finished := finishing_has_framed_result fields state targets budget (.atom "no_target") described accounted
    simpa [Elixir.Aikido.AI.Proxy.Routing.«plan_wait/3», built, waited, Term.getMapKeys, lookup_projection, deadline] using finished
  | some cutoff =>
    let next : StateValues := { state with wait_until := some cutoff }
    let next_fields := Term.mapPut (.atom "wait_until") (.integer cutoff) fields
    refine ⟨next, next_fields, [.tuple #[.atom "wait", state.request_id, .integer cutoff]], ?_, ?_, ?_, ?_, ?_⟩
    · have waiting := described.2.2.2.2.2.2.2.2.2.2.2.2.2.1
      simp [Elixir.Aikido.AI.Proxy.Routing.«plan_wait/3», built, waited, Term.getMapKeys,
        lookup_projection, key_presence, deadline, request, waiting, Erlang.maps.«update/3», next_fields]
    · simp_all [StateValues.describes, next, next_fields, integer_option]
    · exact accounted
    · exact owned
    · exact ⟨rfl, rfl, rfl, fun value => value, Int.le_refl _, Int.le_refl _⟩

 theorem described_selection_has_framed_result (config_fields fields : List (Term × Term)) (state : StateValues)
    (targets : List TargetFields) (required : List Term) (budget now : Int)
    (described : state.describes fields) (accounted : state.accounted budget) (owned : state.belongs_to targets)
    (available : 0 < state.remaining) (idle : state.pending = none) :
    framed_result (Elixir.Aikido.AI.Proxy.Routing.«select_attempt/4» (planning_config config_fields targets required)
      (.map fields) (.integer (state.remaining - 1)) (.integer now)) state targets budget := by
  obtain ⟨candidates, built, members⟩ := described_candidates_are_defined config_fields fields state targets required described
  have selected := selection_is_first_eligible_candidate candidates now
  cases choice : candidates.find? (fun candidate => candidate.eligible now) with
  | none =>
    have waited := described_wait_has_framed_result config_fields fields state targets required budget now described accounted owned
    simpa [Elixir.Aikido.AI.Proxy.Routing.«select_attempt/4», built, selected, choice] using waited
  | some candidate =>
    obtain ⟨next, next_fields, reserved, shape, accounting, deadline, committed, _, request, config, pending, remaining, reservations⟩ :=
      reservation_preserves_described_accounting state fields candidate.id now budget described accounted available idle
    refine ⟨next, next_fields,
      [.tuple #[.atom "attempt", state.request_id, .integer (state.reservations + 1), .atom candidate.id, .integer state.deadline]],
      ?_, shape, accounting, ?_, ?_⟩
    · simpa [Elixir.Aikido.AI.Proxy.Routing.«select_attempt/4», built, selected, choice] using reserved
    · intro ordinal id matched
      have same : ordinal = state.reservations + 1 ∧ id = candidate.id := by simpa [pending] using matched.symm
      obtain ⟨target, member, named⟩ := members candidate (List.mem_of_find?_eq_some choice)
      exact ⟨target, member, by simpa [same.2] using named⟩
    · exact ⟨request, config, deadline, by simp [committed], by omega, by omega⟩

 theorem described_planning_has_framed_result (config_fields fields : List (Term × Term)) (state : StateValues)
    (targets : List TargetFields) (required : List Term) (budget now : Int)
    (described : state.describes fields) (accounted : state.accounted budget) (owned : state.belongs_to targets)
    (idle : state.pending = none) :
    framed_result (Elixir.Aikido.AI.Proxy.Routing.«plan_attempt/3» (planning_config config_fields targets required)
      (.map fields) (.integer now)) state targets budget := by
  have deadline := described.2.2.1
  have remaining := described.2.2.2.1
  have committed := described.2.2.2.2.2.2.2.2.2.1
  cases commitment : state.committed with
  | true =>
    have finished := finishing_has_framed_result fields state targets budget (.atom "partial_output") described accounted
    simpa [Elixir.Aikido.AI.Proxy.Routing.«plan_attempt/3», Elixir.Aikido.AI.Proxy.Routing.«reserve/5»,
      Term.getMapKeys, lookup_projection, deadline, remaining, committed, commitment, boolean_term] using finished
  | false =>
    by_cases expired : state.deadline ≤ now
    · have finished := finishing_has_framed_result fields state targets budget (.atom "expired") described accounted
      have not_before : ¬now < state.deadline := by omega
      simpa [Elixir.Aikido.AI.Proxy.Routing.«plan_attempt/3», Elixir.Aikido.AI.Proxy.Routing.«reserve/5»,
        Term.getMapKeys, lookup_projection, deadline, remaining, committed, commitment, boolean_term,
        Erlang.erlang.«>=/2», Ordering.isGE_iff_ne_lt, Int.compare_eq_lt, not_before] using finished
    · by_cases available : 0 < state.remaining
      · have reserved := described_selection_has_framed_result config_fields fields state targets required budget now
          described accounted owned available idle
        have before : now < state.deadline := by omega
        simpa [Elixir.Aikido.AI.Proxy.Routing.«plan_attempt/3», Elixir.Aikido.AI.Proxy.Routing.«reserve/5»,
          Term.getMapKeys, lookup_projection, deadline, remaining, committed, commitment, boolean_term,
          Erlang.erlang.«>=/2», Erlang.erlang.«>/2», Ordering.isGE_iff_ne_lt, Ordering.isGT_iff_eq_gt,
          Int.compare_eq_lt, Int.compare_eq_gt, before, available] using reserved
      · have finished := finishing_has_framed_result fields state targets budget (.atom "exhausted") described accounted
        have before : now < state.deadline := by omega
        simpa [Elixir.Aikido.AI.Proxy.Routing.«plan_attempt/3», Elixir.Aikido.AI.Proxy.Routing.«reserve/5»,
          Term.getMapKeys, lookup_projection, deadline, remaining, committed, commitment, boolean_term,
          Erlang.erlang.«>=/2», Erlang.erlang.«>/2», Ordering.isGE_iff_ne_lt, Ordering.isGT_iff_eq_gt,
          Int.compare_eq_lt, Int.compare_eq_gt, before, available] using finished

end AikidoProxyProof
