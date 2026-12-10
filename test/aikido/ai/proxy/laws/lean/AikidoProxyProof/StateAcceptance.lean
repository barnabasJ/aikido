module

public import AikidoProxyProof.StatePlanning
public import AikidoProxyProof.Cutoffs

@[expose] public section

set_option maxHeartbeats 4000000
set_option maxRecDepth 8192

namespace AikidoProxyProof
open Lynx

 def outcome_cutoff (cutoff : Option Int) (kind : String) (deadline : Int) : Option Int :=
  match cutoff with
  | some value => some value
  | none => if kind = "quota_exhausted" then some deadline else none

 theorem acceptance_preserves_described_accounting (config_fields fields outcome_fields : List (Term × Term))
    (state : StateValues) (targets : List TargetFields) (required : List Term) (ordinal : Int) (id kind : String)
    (cutoff : Option Int) (flag : Option Bool) (report : Option (List (Term × Term))) (budget : Int)
    (described : state.describes fields) (accounted : state.accounted budget) (owned : state.belongs_to targets)
    (pending : state.pending = some (ordinal, id)) :
    ∃ (next : StateValues) (next_fields : List (Term × Term)),
      Elixir.Aikido.AI.Proxy.Routing.«accept_outcome/3» (planning_config config_fields targets required) (.map fields)
        (.map (accepted_outcome outcome_fields (.atom id) kind cutoff flag report)) = .ok (.map next_fields) ∧
      next.describes next_fields ∧ next.accounted budget ∧ next.belongs_to targets ∧ next.preserves state ∧ next.pending = none := by
  obtain ⟨selected, _, _, found⟩ := configured_id_is_found targets id (owned ordinal id pending)
  have grouped := capacity_keys_follow_declared_groups selected
  obtain ⟨previous, observed⟩ := cooldown_lookup_returns_integer state.cooldowns selected.capacity_key
  let cooldowns := match outcome_cutoff cutoff kind state.deadline with
    | none => state.cooldowns
    | some value => bind_integer selected.capacity_key (max previous value) state.cooldowns
  let outcome := accepted_outcome outcome_fields (.atom id) kind cutoff flag report
  let next : StateValues := { state with
    pending := none, phase := .ready, last_outcome := .map outcome, cooldowns := cooldowns,
    dispatches := state.dispatches + if flag = some true then 1 else 0,
    unknown := state.unknown + if flag = none then 1 else 0,
    usage := state.usage ++ match report with | none => [] | some value => [.map value] }
  let next_fields := Term.mapPut (.atom "usage") (Term.list next.usage) <|
    Term.mapPut (.atom "unknown_dispatches") (.integer next.unknown) <|
    Term.mapPut (.atom "dispatches") (.integer next.dispatches) <|
    Term.mapPut (.atom "last_outcome") (.map outcome) <|
    Term.mapPut (.atom "cooldowns") (encoded_cooldowns cooldowns) <|
    Term.mapPut (.atom "status") (.atom "ready") <|
    Term.mapPut (.atom "pending") (.atom "nil") fields
  refine ⟨next, next_fields, ?_, ?_, ?_, ?_, ?_, rfl⟩
  · rcases described with ⟨h0, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16⟩
    simp only [encoded_cooldowns] at observed
    cases cutoff with
    | none =>
      by_cases rate : kind = "rate_limited" <;> by_cases quota : kind = "quota_exhausted"
      all_goals
        cases flag with
        | none =>
          cases report <;> simp [Elixir.Aikido.AI.Proxy.Routing.«accept_outcome/3», planning_config,
            accepted_outcome, dispatch_flag, usage_term, append_single_value, next_fields, next, outcome, cooldowns, outcome_cutoff,
            Term.getMapKeys, lookup_projection, key_presence,
            Erlang.maps.«update/3», Erlang.maps.«put/3», Erlang.erlang.«==/2», merged_cutoff_is_maximum,
            binding_integer_preserves_mapped_entries, encoded_cooldowns, *]
        | some value =>
          cases value <;> cases report <;> simp [Elixir.Aikido.AI.Proxy.Routing.«accept_outcome/3», planning_config,
            accepted_outcome, dispatch_flag, usage_term, append_single_value, next_fields, next, outcome, cooldowns, outcome_cutoff,
            Term.getMapKeys, lookup_projection, key_presence,
            Erlang.maps.«update/3», Erlang.maps.«put/3», Erlang.erlang.«==/2», merged_cutoff_is_maximum,
            binding_integer_preserves_mapped_entries, encoded_cooldowns, *]
    | some value =>
      cases flag with
      | none =>
        cases report <;> simp [Elixir.Aikido.AI.Proxy.Routing.«accept_outcome/3», planning_config,
          accepted_outcome, dispatch_flag, usage_term, append_single_value, next_fields, next, outcome, cooldowns, outcome_cutoff,
          Term.getMapKeys, lookup_projection, key_presence, Erlang.maps.«update/3», Erlang.maps.«put/3»,
          Erlang.erlang.«==/2», merged_cutoff_is_maximum, binding_integer_preserves_mapped_entries, encoded_cooldowns, *]
      | some value =>
        cases value <;> cases report <;> simp [Elixir.Aikido.AI.Proxy.Routing.«accept_outcome/3», planning_config,
          accepted_outcome, dispatch_flag, usage_term, append_single_value, next_fields, next, outcome, cooldowns, outcome_cutoff,
          Term.getMapKeys, lookup_projection, key_presence, Erlang.maps.«update/3», Erlang.maps.«put/3»,
          Erlang.erlang.«==/2», merged_cutoff_is_maximum, binding_integer_preserves_mapped_entries, encoded_cooldowns, *]
  · simp_all [StateValues.describes, next, next_fields, pending_term, RequestPhase.encoded]
  · simp [StateValues.accounted, pending] at accounted
    cases flag with
    | none => simp [StateValues.accounted, next]; omega
    | some value => cases value <;> simp [StateValues.accounted, next] <;> omega
  · simp [StateValues.belongs_to, next]
  · exact ⟨rfl, rfl, rfl, fun value => value, Int.le_refl _, Int.le_refl _⟩

end AikidoProxyProof
