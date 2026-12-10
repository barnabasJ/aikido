module

public import AikidoProxyProof.Waits
public import AikidoProxyProof.Finishing

@[expose] public section

set_option maxHeartbeats 4000000
set_option maxRecDepth 8192

namespace AikidoProxyProof
open Lynx

 def planning_fields (fields : List (Term × Term)) (committed : Bool) (unknown : Int)
    (cooldowns : List (Term × Int)) : List (Term × Term) :=
  Term.mapPut (.atom "committed?") (boolean_term committed) <|
  Term.mapPut (.atom "unknown_dispatches") (.integer unknown) <|
  Term.mapPut (.atom "cooldowns") (encoded_cooldowns cooldowns) <|
  Term.mapPut (.atom "result") (.atom "nil") fields

 def planning_config (fields : List (Term × Term)) (targets : List TargetFields)
    (required : List Term) : Term := .map <|
  Term.mapPut (.atom "targets") (encoded_targets targets) <|
  Term.mapPut (.atom "required_capabilities") (Term.list required) fields

 def budget_result (value : Except Exception Term) (remaining reservations deadline : Int) : Prop :=
  ∃ (next : List (Term × Term)) (effects : Term) (available reserved : Int),
    value = .ok (.tuple #[.atom "ok", .map next, effects]) ∧
    Term.mapLookup next (.atom "remaining") = some (.integer available) ∧
    Term.mapLookup next (.atom "reservations") = some (.integer reserved) ∧
    Term.mapLookup next (.atom "deadline_at") = some (.integer deadline) ∧
    available + reserved = remaining + reservations ∧ available ≤ remaining ∧
    reservations ≤ reserved ∧ 0 ≤ available

 theorem planning_candidates_are_defined (config_fields fields : List (Term × Term)) (request : Term)
    (targets : List TargetFields) (required : List Term) (ids : List String) (cooldowns : List (Term × Int))
    (remaining reservations deadline unknown : Int) (committed : Bool) :
    ∃ candidates : List CandidateFields,
      Elixir.Aikido.AI.Proxy.Routing.«candidates/2» (planning_config config_fields targets required)
        (.map (prepared (planning_fields fields committed unknown cooldowns) request (ids.map Term.atom)
          remaining reservations deadline)) = .ok (encoded_candidates candidates) := by
  obtain ⟨candidates, built, _, _⟩ := candidates_are_defined_and_configured ids targets required cooldowns
  refine ⟨candidates, ?_⟩
  simpa [Elixir.Aikido.AI.Proxy.Routing.«candidates/2», planning_config, prepared, planning_fields,
    Term.getMapKeys, lookup_projection] using built

 theorem planning_finish_preserves_budget (fields : List (Term × Term)) (request : Term)
    (ids : List Term) (remaining reservations deadline unknown : Int) (committed : Bool)
    (cooldowns : List (Term × Int)) (result : Term) (nonnegative : 0 ≤ remaining) :
    budget_result (Elixir.Aikido.AI.Proxy.Routing.«finish/2»
      (.map (prepared (planning_fields fields committed unknown cooldowns) request ids remaining reservations deadline)) result)
      remaining reservations deadline := by
  simp [budget_result, Elixir.Aikido.AI.Proxy.Routing.«finish/2», prepared, planning_fields,
    Term.getMapKeys, lookup_projection, key_presence, Erlang.maps.«update/3»]
  omega

 theorem planning_wait_preserves_budget (config_fields fields : List (Term × Term)) (request : Term)
    (targets : List TargetFields) (required : List Term) (ids : List String) (cooldowns : List (Term × Int))
    (remaining reservations deadline unknown now : Int) (committed : Bool) (nonnegative : 0 ≤ remaining) :
    budget_result (Elixir.Aikido.AI.Proxy.Routing.«plan_wait/3» (planning_config config_fields targets required)
      (.map (prepared (planning_fields fields committed unknown cooldowns) request (ids.map Term.atom)
        remaining reservations deadline)) (.integer now)) remaining reservations deadline := by
  obtain ⟨candidates, built⟩ := planning_candidates_are_defined config_fields fields request targets required ids cooldowns
    remaining reservations deadline unknown committed
  obtain ⟨cutoff, waited, bounds⟩ := earliest_wait_is_defined_and_bounded candidates now deadline none (by simp)
  simp only [prepared] at built
  simp only [integer_option] at waited
  cases cutoff with
  | none =>
    have finished := planning_finish_preserves_budget fields request (ids.map Term.atom) remaining reservations deadline unknown
      committed cooldowns (.atom "no_target") nonnegative
    simpa [Elixir.Aikido.AI.Proxy.Routing.«plan_wait/3», built, waited, integer_option,
      prepared, Term.getMapKeys, lookup_projection] using finished
  | some cutoff =>
    simp [Elixir.Aikido.AI.Proxy.Routing.«plan_wait/3», built, waited,
      prepared, Term.getMapKeys, lookup_projection, Erlang.maps.«update/3», key_presence, budget_result]
    omega

 theorem planning_selection_preserves_budget (config_fields fields : List (Term × Term)) (request : Term)
    (targets : List TargetFields) (required : List Term) (ids : List String) (cooldowns : List (Term × Int))
    (remaining reservations deadline unknown now : Int) (committed : Bool) (positive : 0 < remaining) :
    budget_result (Elixir.Aikido.AI.Proxy.Routing.«select_attempt/4» (planning_config config_fields targets required)
      (.map (prepared (planning_fields fields committed unknown cooldowns) request (ids.map Term.atom)
        remaining reservations deadline)) (.integer (remaining - 1)) (.integer now)) remaining reservations deadline := by
  obtain ⟨candidates, built⟩ := planning_candidates_are_defined config_fields fields request targets required ids cooldowns
    remaining reservations deadline unknown committed
  have selected := selection_is_first_eligible_candidate candidates now
  cases choice : candidates.find? (fun candidate => candidate.eligible now) with
  | none =>
    have waited := planning_wait_preserves_budget config_fields fields request targets required ids cooldowns
      remaining reservations deadline unknown now committed (by omega)
    simpa [Elixir.Aikido.AI.Proxy.Routing.«select_attempt/4», built, selected, choice] using waited
  | some target =>
    obtain ⟨next, reserved, available, count, preserved, _, _, _, conserved⟩ :=
      reservation_preserves_accounting (planning_fields fields committed unknown cooldowns) request (.atom target.id)
        (ids.map Term.atom) remaining reservations deadline now
    refine ⟨next, Term.list [.tuple #[.atom "attempt", request, .integer (reservations + 1), .atom target.id, .integer deadline]],
      remaining - 1, reservations + 1, ?_, available, count, preserved, conserved, by omega, by omega, by omega⟩
    simpa [Elixir.Aikido.AI.Proxy.Routing.«select_attempt/4», built, selected, choice] using reserved

 theorem planning_attempt_is_defined_and_conserves_budget (config_fields fields : List (Term × Term)) (request : Term)
    (targets : List TargetFields) (required : List Term) (ids : List String) (cooldowns : List (Term × Int))
    (remaining reservations deadline unknown now : Int) (committed : Bool) (nonnegative : 0 ≤ remaining) :
    budget_result (Elixir.Aikido.AI.Proxy.Routing.«plan_attempt/3» (planning_config config_fields targets required)
      (.map (prepared (planning_fields fields committed unknown cooldowns) request (ids.map Term.atom)
        remaining reservations deadline)) (.integer now)) remaining reservations deadline := by
  cases committed with
  | true =>
    have finished := planning_finish_preserves_budget fields request (ids.map Term.atom) remaining reservations deadline unknown
      true cooldowns (.atom "partial_output") nonnegative
    simpa [Elixir.Aikido.AI.Proxy.Routing.«plan_attempt/3», Elixir.Aikido.AI.Proxy.Routing.«reserve/5»,
      prepared, planning_fields, boolean_term, Term.getMapKeys, lookup_projection] using finished
  | false =>
    by_cases expired : deadline ≤ now
    · have finished := planning_finish_preserves_budget fields request (ids.map Term.atom) remaining reservations deadline unknown
        false cooldowns (.atom "expired") nonnegative
      have not_before : ¬now < deadline := by omega
      simpa [Elixir.Aikido.AI.Proxy.Routing.«plan_attempt/3», Elixir.Aikido.AI.Proxy.Routing.«reserve/5»,
        prepared, planning_fields, boolean_term, Term.getMapKeys, lookup_projection,
        Erlang.erlang.«>=/2», Ordering.isGE_iff_ne_lt, Int.compare_eq_lt, not_before] using finished
    · by_cases positive : 0 < remaining
      · have reserved := planning_selection_preserves_budget config_fields fields request targets required ids cooldowns
          remaining reservations deadline unknown now false positive
        have before : now < deadline := by omega
        simpa [Elixir.Aikido.AI.Proxy.Routing.«plan_attempt/3», Elixir.Aikido.AI.Proxy.Routing.«reserve/5»,
          prepared, planning_fields, boolean_term, Term.getMapKeys, lookup_projection,
          Erlang.erlang.«>=/2», Erlang.erlang.«>/2», Ordering.isGE_iff_ne_lt, Ordering.isGT_iff_eq_gt,
          Int.compare_eq_lt, Int.compare_eq_gt, before, positive] using reserved
      · have finished := planning_finish_preserves_budget fields request (ids.map Term.atom) remaining reservations deadline unknown
          false cooldowns (.atom "exhausted") nonnegative
        have before : now < deadline := by omega
        simpa [Elixir.Aikido.AI.Proxy.Routing.«plan_attempt/3», Elixir.Aikido.AI.Proxy.Routing.«reserve/5»,
          prepared, planning_fields, boolean_term, Term.getMapKeys, lookup_projection,
          Erlang.erlang.«>=/2», Erlang.erlang.«>/2», Ordering.isGE_iff_ne_lt, Ordering.isGT_iff_eq_gt,
          Int.compare_eq_lt, Int.compare_eq_gt, before, positive] using finished

end AikidoProxyProof
