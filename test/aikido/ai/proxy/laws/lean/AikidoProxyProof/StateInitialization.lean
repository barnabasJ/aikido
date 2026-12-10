module

public import AikidoProxyProof.StatePlanning

@[expose] public section

set_option maxHeartbeats 4000000
set_option maxRecDepth 8192

namespace AikidoProxyProof
open Lynx

 def configuration_entries (fields policy_fields : List (Term × Term)) (id name : Term)
    (targets : List TargetFields) (required : List Term) (budget : Int) : List (Term × Term) :=
  match configured fields policy_fields id name targets required budget with
  | .map entries => entries
  | _ => []

 def configuration_identity (policy_fields : List (Term × Term)) (id name : Term)
    (targets : List TargetFields) (required : List Term) (budget : Int) : Term :=
  .tuple #[id, name, encoded_targets targets, .map (Term.mapPut (.atom "max_attempts") (.integer budget) policy_fields), Term.list required]

 theorem configured_as_planning_configuration (fields policy_fields : List (Term × Term)) (id name : Term)
    (targets : List TargetFields) (required : List Term) (budget : Int) :
    planning_config (configuration_entries fields policy_fields id name targets required budget) targets required =
      configured fields policy_fields id name targets required budget := by
  have target_binding : Term.mapLookup (configuration_entries fields policy_fields id name targets required budget) (.atom "targets") =
      some (encoded_targets targets) := by simp [configuration_entries, configured]
  have required_binding : Term.mapLookup (configuration_entries fields policy_fields id name targets required budget) (.atom "required_capabilities") =
      some (Term.list required) := by simp [configuration_entries, configured]
  change Term.map (Term.mapPut (.atom "targets") (encoded_targets targets)
    (Term.mapPut (.atom "required_capabilities") (Term.list required)
      (configuration_entries fields policy_fields id name targets required budget))) =
        Term.map (configuration_entries fields policy_fields id name targets required budget)
  rw [rebinding_existing_value _ _ _ required_binding, rebinding_existing_value _ _ _ target_binding]

 theorem configured_identity_is_defined (fields policy_fields : List (Term × Term)) (id name : Term)
    (targets : List TargetFields) (required : List Term) (budget : Int) :
    Elixir.Aikido.AI.Proxy.Config.«identity/1» (configured fields policy_fields id name targets required budget) =
      .ok (configuration_identity policy_fields id name targets required budget) := by
  simp [Elixir.Aikido.AI.Proxy.Config.«identity/1», configured, configuration_identity, Term.getMapKeys, lookup_projection]

 def initial_values (policy_fields : List (Term × Term)) (id name request : Term)
    (targets : List TargetFields) (required : List Term) (budget deadline : Int) : StateValues :=
  { config_id := configuration_identity policy_fields id name targets required budget,
    request_id := request, deadline := deadline, remaining := budget, reservations := 0,
    dispatches := 0, unknown := 0, pending := none, phase := .ready, committed := false,
    ids := targets.map TargetFields.id, cooldowns := [], usage := [], wait_until := none,
    reserved_at := .atom "nil", result := .atom "nil", last_outcome := .atom "nil" }

 def initial_bindings (policy_fields : List (Term × Term)) (id name request : Term)
    (targets : List TargetFields) (required : List Term) (budget deadline : Int) : List (Term × Term) :=
  [(.atom "__struct__", .atom "Elixir.Aikido.AI.Proxy.RequestState"),
   (.atom "committed?", .atom "false"), (.atom "cooldowns", .map []), (.atom "correlation", .map []),
   (.atom "dispatches", .integer 0), (.atom "last_outcome", .atom "nil"), (.atom "pending", .atom "nil"),
   (.atom "reservations", .integer 0), (.atom "reserved_at", .atom "nil"), (.atom "result", .atom "nil"),
   (.atom "status", .atom "ready"), (.atom "unknown_dispatches", .integer 0), (.atom "usage", .nil),
   (.atom "wait_until", .atom "nil"), (.atom "config_id", configuration_identity policy_fields id name targets required budget),
   (.atom "request_id", request), (.atom "deadline_at", .integer deadline), (.atom "remaining", .integer budget),
   (.atom "remaining_targets", Term.list (targets.map (fun target => Term.atom target.id)))]

 theorem initial_state_has_valid_accounting (fields policy_fields : List (Term × Term)) (id name request : Term)
    (targets : List TargetFields) (required : List Term) (budget deadline : Int) (nonnegative : 0 ≤ budget) :
    ∃ (state : StateValues) (state_fields : List (Term × Term)),
      Elixir.Aikido.AI.Proxy.Routing.«initial/3» (configured fields policy_fields id name targets required budget) request (.integer deadline) =
        .ok (.map state_fields) ∧ state.describes state_fields ∧ state.accounted budget ∧ state.belongs_to targets ∧
      state.config_id = configuration_identity policy_fields id name targets required budget ∧
      state.request_id = request ∧ state.deadline = deadline := by
  let state := initial_values policy_fields id name request targets required budget deadline
  refine ⟨state, initial_bindings policy_fields id name request targets required budget deadline, ?_, ?_, ?_, ?_, rfl, rfl, rfl⟩
  · simp [Elixir.Aikido.AI.Proxy.Routing.«initial/3», configured,
      Elixir.Aikido.AI.Proxy.Config.«identity/1», Term.getMapKeys, lookup_projection, target_ids_are_configured_ids, initial_bindings, configuration_identity]
  · simp [StateValues.describes, state, initial_values, initial_bindings, configuration_identity, pending_term, RequestPhase.encoded,
      boolean_term, encoded_cooldowns, integer_option, Term.mapLookup, Term.equalExact_eq_decide, List.map_map]
    rfl
  · simp [StateValues.accounted, state, initial_values, nonnegative]
  · simp [StateValues.belongs_to, state, initial_values]

end AikidoProxyProof
