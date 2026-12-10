module

public import AikidoProxyProof.RatePolicy
public import AikidoProxyProof.Events

@[expose] public section

set_option maxHeartbeats 4000000
set_option maxRecDepth 8192

namespace AikidoProxyProof
open Lynx

 theorem retry_current_has_framed_result (config_fields fields : List (Term × Term)) (state : StateValues)
    (targets : List TargetFields) (required : List Term) (target : String) (cutoff budget now : Int)
    (described : state.describes fields) (accounted : state.accounted budget) (owned : state.belongs_to targets)
    (idle : state.pending = none) :
    framed_result (Elixir.Aikido.AI.Proxy.Routing.«retry_current/5» (planning_config config_fields targets required)
      (.map fields) (.atom target) (.integer cutoff) (.integer now)) state targets budget := by
  let inserted : StateValues := {state with ids := target :: state.ids}
  let inserted_fields := Term.mapPut (.atom "remaining_targets") (Term.list (inserted.ids.map Term.atom)) fields
  have shape : inserted.describes inserted_fields := by simp_all [StateValues.describes, inserted, inserted_fields]
  have accounting : inserted.accounted budget := accounted
  have ownership : inserted.belongs_to targets := owned
  have preserved : inserted.preserves state := ⟨rfl, rfl, rfl, fun value => value, Int.le_refl _, Int.le_refl _⟩
  have ids := described.2.2.2.2.2.2.2.2.2.2.1
  by_cases ready : cutoff ≤ now
  · have result := framed_result_transfers _ state inserted targets budget preserved
      (described_planning_has_framed_result config_fields inserted_fields inserted targets required budget now
        shape accounting ownership idle)
    simpa [Elixir.Aikido.AI.Proxy.Routing.«retry_current/5», Term.getMapKeys, lookup_projection, key_presence,
      ids, Erlang.maps.«update/3», inserted_fields, inserted, Erlang.erlang.«=</2»,
      Ordering.isLE_iff_ne_gt, Int.compare_eq_gt, show ¬now < cutoff by omega] using result
  · let next : StateValues := { inserted with wait_until := some cutoff }
    let next_fields := Term.mapPut (.atom "wait_until") (.integer cutoff) inserted_fields
    refine ⟨next, next_fields, [.tuple #[.atom "wait", state.request_id, .integer cutoff]], ?_, ?_, accounted, owned, ?_⟩
    · have waiting := described.2.2.2.2.2.2.2.2.2.2.2.2.2.1
      have request := described.2.1
      simp [Elixir.Aikido.AI.Proxy.Routing.«retry_current/5», Term.getMapKeys, lookup_projection, key_presence,
        ids, waiting, request, Erlang.maps.«update/3», inserted_fields, inserted, next_fields,
        Erlang.erlang.«=</2», Ordering.isLE_iff_ne_gt, Int.compare_eq_gt, show now < cutoff by omega]
    · simp_all [StateValues.describes, next, next_fields, inserted, inserted_fields, integer_option]
    · exact ⟨rfl, rfl, rfl, fun value => value, Int.le_refl _, Int.le_refl _⟩

 theorem rate_limit_has_framed_result (config_fields fields : List (Term × Term)) (state : StateValues)
    (targets : List TargetFields) (required : List Term) (outcome : OutcomeValues) (policy : RetryPolicy)
    (budget now : Int) (described : state.describes fields) (accounted : state.accounted budget)
    (owned : state.belongs_to targets) (idle : state.pending = none)
    (configured_policy : Term.mapLookup config_fields (.atom "policy") = some policy.encoded)
    (target_present : ∃ target ∈ targets, target.id = outcome.target) :
    framed_result (Elixir.Aikido.AI.Proxy.Routing.«plan_rate_limit/4» (planning_config config_fields targets required)
      (.map fields) outcome.encoded (.integer now)) state targets budget := by
  obtain ⟨selected, _, _, found⟩ := configured_id_is_found targets outcome.target target_present
  have grouped := capacity_keys_follow_declared_groups selected
  obtain ⟨previous, observed⟩ := cooldown_lookup_returns_integer state.cooldowns selected.capacity_key
  simp only [encoded_cooldowns] at observed
  let cutoff := max previous (outcome.cutoff.getD (now + policy.backoff))
  let updated : StateValues := {state with cooldowns := bind_integer selected.capacity_key cutoff state.cooldowns}
  let updated_fields := Term.mapPut (.atom "cooldowns") (encoded_cooldowns updated.cooldowns) fields
  have shape : updated.describes updated_fields := by simp_all [StateValues.describes, updated, updated_fields]
  have accounting : updated.accounted budget := accounted
  have ownership : updated.belongs_to targets := owned
  have preserved : updated.preserves state := ⟨rfl, rfl, rfl, fun value => value, Int.le_refl _, Int.le_refl _⟩
  obtain ⟨candidates, built, _⟩ := described_candidates_are_defined config_fields updated_fields updated targets required shape
  simp only [planning_config, updated_fields, updated, encoded_cooldowns] at built
  have selected_candidate := selection_is_first_eligible_candidate candidates now
  have remaining := described.2.2.2.1
  have deadline := described.2.2.1
  have cooldowns := described.2.2.2.2.2.2.2.2.2.2.2.1
  have threshold := policy.threshold_present
  have backoff := policy.backoff_present
  cases choice : candidates.find? (fun candidate => candidate.eligible now) with
  | none =>
    obtain ⟨decision, decided⟩ := retry_decision_is_defined state.remaining cutoff state.deadline policy.threshold now false
    cases decision
    all_goals
      first
      | have result := framed_result_transfers _ state updated targets budget preserved
          (described_planning_has_framed_result config_fields updated_fields updated targets required budget now shape accounting ownership idle)
        cases cutoff_case : outcome.cutoff <;>
          simp only [cutoff, cutoff_case, Option.getD, boolean_term] at built decided result <;>
          simpa [Elixir.Aikido.AI.Proxy.Routing.«plan_rate_limit/4», planning_config, OutcomeValues.encoded,
            accepted_outcome, Term.getMapKeys, lookup_projection, key_presence, configured_policy, RetryPolicy.encoded,
            found, grouped, cooldowns, observed, merged_cutoff_is_maximum, binding_integer_preserves_mapped_entries,
            Erlang.maps.«put/3», Erlang.maps.«update/3», encoded_cooldowns, updated_fields, updated, cutoff,
            built, selected_candidate, choice, remaining, deadline, threshold, backoff, decided,
            boolean_term, Erlang.erlang.«/=/2», integer_option, cutoff_case] using result
      | have result := framed_result_transfers _ state updated targets budget preserved
          (retry_current_has_framed_result config_fields updated_fields updated targets required outcome.target cutoff budget now
            shape accounting ownership idle)
        cases cutoff_case : outcome.cutoff <;>
          simp only [cutoff, cutoff_case, Option.getD, boolean_term] at built decided result <;>
          simpa [Elixir.Aikido.AI.Proxy.Routing.«plan_rate_limit/4», planning_config, OutcomeValues.encoded,
            accepted_outcome, Term.getMapKeys, lookup_projection, key_presence, configured_policy, RetryPolicy.encoded,
            found, grouped, cooldowns, observed, merged_cutoff_is_maximum, binding_integer_preserves_mapped_entries,
            Erlang.maps.«put/3», Erlang.maps.«update/3», encoded_cooldowns, updated_fields, updated, cutoff,
            built, selected_candidate, choice, remaining, deadline, threshold, backoff, decided,
            boolean_term, Erlang.erlang.«/=/2», integer_option, cutoff_case] using result
  | some candidate =>
    obtain ⟨decision, decided⟩ := retry_decision_is_defined state.remaining cutoff state.deadline policy.threshold now true
    cases decision
    all_goals
      first
      | have result := framed_result_transfers _ state updated targets budget preserved
          (described_planning_has_framed_result config_fields updated_fields updated targets required budget now shape accounting ownership idle)
        cases cutoff_case : outcome.cutoff <;>
          simp only [cutoff, cutoff_case, Option.getD, boolean_term] at built decided result <;>
          simpa [Elixir.Aikido.AI.Proxy.Routing.«plan_rate_limit/4», planning_config, OutcomeValues.encoded,
            accepted_outcome, Term.getMapKeys, lookup_projection, key_presence, configured_policy, RetryPolicy.encoded,
            found, grouped, cooldowns, observed, merged_cutoff_is_maximum, binding_integer_preserves_mapped_entries,
            Erlang.maps.«put/3», Erlang.maps.«update/3», encoded_cooldowns, updated_fields, updated, cutoff,
            built, selected_candidate, choice, remaining, deadline, threshold, backoff, decided,
            boolean_term, Erlang.erlang.«/=/2», integer_option, cutoff_case] using result
      | have result := framed_result_transfers _ state updated targets budget preserved
          (retry_current_has_framed_result config_fields updated_fields updated targets required outcome.target cutoff budget now
            shape accounting ownership idle)
        cases cutoff_case : outcome.cutoff <;>
          simp only [cutoff, cutoff_case, Option.getD, boolean_term] at built decided result <;>
          simpa [Elixir.Aikido.AI.Proxy.Routing.«plan_rate_limit/4», planning_config, OutcomeValues.encoded,
            accepted_outcome, Term.getMapKeys, lookup_projection, key_presence, configured_policy, RetryPolicy.encoded,
            found, grouped, cooldowns, observed, merged_cutoff_is_maximum, binding_integer_preserves_mapped_entries,
            Erlang.maps.«put/3», Erlang.maps.«update/3», encoded_cooldowns, updated_fields, updated, cutoff,
            built, selected_candidate, choice, remaining, deadline, threshold, backoff, decided,
            boolean_term, Erlang.erlang.«/=/2», integer_option, cutoff_case] using result

end AikidoProxyProof
