module

public import AikidoProxyProof.StateTransition
public import AikidoProxyProof.StateInitialization

@[expose] public section

set_option maxHeartbeats 4000000
set_option maxRecDepth 8192

namespace AikidoProxyProof
open Lynx

 theorem public_transition_preserves_accounting (config_fields fields : List (Term × Term)) (policy : RetryPolicy)
    (id name : Term) (state : StateValues) (targets : List TargetFields) (required : List Term)
    (event : RequestEvent) (budget now : Int) (described : state.describes fields)
    (accounted : state.accounted budget) (owned : state.belongs_to targets)
    (pinned : state.config_id = configuration_identity policy.fields id name targets required budget) :
    framed_result (Elixir.Aikido.AI.Proxy.Routing.«transition/4»
      (configured config_fields policy.fields id name targets required budget) (.map fields) event.encoded (.integer now))
      state targets budget := by
  have native := transition_preserves_described_accounting
    (configuration_entries config_fields policy.fields id name targets required budget) fields state targets required (policy.with_budget budget) (by simp [configuration_entries, configured, RetryPolicy.with_budget, RetryPolicy.encoded]) event budget now
    described accounted owned
  rw [configured_as_planning_configuration] at native
  have config := described.1
  simpa [Elixir.Aikido.AI.Proxy.Routing.«transition/4», configured_identity_is_defined, Term.getMapKeys,
    lookup_projection, config, pinned, Erlang.erlang.«==/2»] using native

 def native_transition_sequence (config state : Term) : List (RequestEvent × Int) → Except Exception Term
  | [] => .ok state
  | (event, now) :: rest => do
    let result ← Elixir.Aikido.AI.Proxy.Routing.«transition/4» config state event.encoded (.integer now)
    match result with
    | .tuple ⟨[.atom "ok", next, _effects]⟩ => native_transition_sequence config next rest
    | _ => .error (.error (.atom "invalid_routing_result"))

 theorem finite_sequences_preserve_accounting (config_fields fields : List (Term × Term)) (policy : RetryPolicy)
    (id name : Term) (state : StateValues) (targets : List TargetFields) (required : List Term)
    (steps : List (RequestEvent × Int)) (budget : Int) (described : state.describes fields)
    (accounted : state.accounted budget) (owned : state.belongs_to targets)
    (pinned : state.config_id = configuration_identity policy.fields id name targets required budget) :
    ∃ (next : StateValues) (next_fields : List (Term × Term)),
      native_transition_sequence (configured config_fields policy.fields id name targets required budget) (.map fields) steps =
        .ok (.map next_fields) ∧ next.describes next_fields ∧ next.accounted budget ∧ next.belongs_to targets ∧
      next.preserves state := by
  induction steps generalizing state fields with
  | nil => exact ⟨state, fields, rfl, described, accounted, owned, rfl, rfl, rfl, (fun value => value), Int.le_refl _, Int.le_refl _⟩
  | cons first tail ih =>
    rcases first with ⟨event, now⟩
    obtain ⟨middle, middle_fields, effects, advanced, shape, accounting, ownership, preserved⟩ :=
      public_transition_preserves_accounting config_fields fields policy id name state targets required event budget now
        described accounted owned pinned
    have still_pinned : middle.config_id = configuration_identity policy.fields id name targets required budget := by
      rw [preserved.2.1, pinned]
    obtain ⟨next, next_fields, completed, final_shape, final_accounting, final_ownership, final_preserved⟩ :=
      ih middle_fields middle shape accounting ownership still_pinned
    refine ⟨next, next_fields, ?_, final_shape, final_accounting, final_ownership,
      preservation_is_transitive state middle next preserved final_preserved⟩
    simpa [native_transition_sequence, advanced] using completed

 theorem initialized_sequences_are_defined_and_bounded (config_fields : List (Term × Term)) (policy : RetryPolicy)
    (id name request : Term) (targets : List TargetFields) (required : List Term)
    (steps : List (RequestEvent × Int)) (budget deadline : Int) (nonnegative : 0 ≤ budget) :
    ∃ (next : StateValues) (initial_fields next_fields : List (Term × Term)),
      Elixir.Aikido.AI.Proxy.Routing.«initial/3» (configured config_fields policy.fields id name targets required budget) request (.integer deadline) =
        .ok (.map initial_fields) ∧
      native_transition_sequence (configured config_fields policy.fields id name targets required budget) (.map initial_fields) steps =
        .ok (.map next_fields) ∧ next.describes next_fields ∧ next.accounted budget ∧
      next.reservations ≤ budget ∧ next.dispatches + next.unknown ≤ budget ∧ next.deadline = deadline ∧ next.request_id = request := by
  obtain ⟨initial, initial_fields, initialized, described, accounted, owned, pinned, initial_request, initial_deadline⟩ :=
    initial_state_has_valid_accounting config_fields policy.fields id name request targets required budget deadline nonnegative
  obtain ⟨next, next_fields, completed, shape, accounting, _, preserved⟩ :=
    finite_sequences_preserve_accounting config_fields initial_fields policy id name initial targets required steps budget
      described accounted owned pinned
  obtain ⟨reservations_bounded, dispatches_bounded⟩ := accounted_state_is_bounded next budget accounting
  exact ⟨next, initial_fields, next_fields, initialized, completed, shape, accounting, reservations_bounded,
    dispatches_bounded, preserved.2.2.1.trans initial_deadline, preserved.1.trans initial_request⟩

end AikidoProxyProof
