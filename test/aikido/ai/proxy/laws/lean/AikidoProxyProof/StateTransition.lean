module

public import AikidoProxyProof.MatchedOutcome
public import AikidoProxyProof.StateCommitment

@[expose] public section

set_option maxHeartbeats 4000000
set_option maxRecDepth 8192

namespace AikidoProxyProof
open Lynx

 theorem transition_preserves_described_accounting (config_fields fields : List (Term × Term)) (state : StateValues)
    (targets : List TargetFields) (required : List Term) (policy : RetryPolicy)
    (configured_policy : Term.mapLookup config_fields (.atom "policy") = some policy.encoded) (event : RequestEvent) (budget now : Int)
    (described : state.describes fields) (accounted : state.accounted budget) (owned : state.belongs_to targets) :
    framed_result (Elixir.Aikido.AI.Proxy.Routing.«do_transition/4» (planning_config config_fields targets required)
      (.map fields) event.encoded (.integer now)) state targets budget := by
  have deadline := described.2.2.1
  have current := described.2.2.2.2.2.2.2.1
  have request := described.2.1
  have status := described.2.2.2.2.2.2.2.2.1
  have waiting := described.2.2.2.2.2.2.2.2.2.2.2.2.2.1
  have unchanged := unchanged_state_has_framed_result fields state targets budget described accounted owned
  cases phase : state.phase
  case terminal =>
    simpa [Elixir.Aikido.AI.Proxy.Routing.«do_transition/4», Term.getMapKeys, lookup_projection, status, phase,
      RequestPhase.encoded] using unchanged
  all_goals
    by_cases expired : state.deadline ≤ now
    · have result := finishing_has_framed_result fields state targets budget (.atom "expired") described accounted
      have not_before : ¬now < state.deadline := by omega
      simpa [Elixir.Aikido.AI.Proxy.Routing.«do_transition/4», Term.getMapKeys, lookup_projection, status, phase,
        RequestPhase.encoded, deadline, Erlang.erlang.«>=/2», Ordering.isGE_iff_ne_lt, Int.compare_eq_lt, not_before] using result
    · have before : now < state.deadline := by omega
      cases event with
      | cancel =>
        have result := finishing_has_framed_result fields state targets budget (.atom "cancelled") described accounted
        simp [Elixir.Aikido.AI.Proxy.Routing.«do_transition/4», Term.getMapKeys, lookup_projection,
          RequestPhase.encoded, RequestEvent.encoded,

          Erlang.erlang.«>=/2»,
          Ordering.isGE_iff_ne_lt, Int.compare_eq_lt, *]
      | irrelevant =>
        cases pending_case : state.pending
        all_goals try (rename_i value; rcases value with ⟨ordinal, id⟩)
        all_goals
          have result := unchanged
          simp [Elixir.Aikido.AI.Proxy.Routing.«do_transition/4», Term.getMapKeys, lookup_projection,
            RequestPhase.encoded, RequestEvent.encoded, pending_term,

            Erlang.erlang.«>=/2»,
            Ordering.isGE_iff_ne_lt, Int.compare_eq_lt, *]
      | advance =>
        cases wait_case : state.wait_until with
        | none =>
          cases pending : state.pending with
          | none =>
            have result := described_planning_has_framed_result config_fields fields state targets required budget now described accounted owned pending
            simp [Elixir.Aikido.AI.Proxy.Routing.«do_transition/4», Term.getMapKeys, lookup_projection,
              RequestPhase.encoded, RequestEvent.encoded, pending_term, integer_option,

              Erlang.erlang.«>=/2», Erlang.erlang.«</2»,
              Ordering.isGE_iff_ne_lt, Ordering.isLT_iff_eq_lt, Int.compare_eq_lt, *]
          | some value =>
            rcases value with ⟨ordinal, id⟩
            have result := unchanged
            simp [Elixir.Aikido.AI.Proxy.Routing.«do_transition/4», Term.getMapKeys, lookup_projection,
              RequestPhase.encoded, RequestEvent.encoded, pending_term, integer_option,

              Erlang.erlang.«>=/2», Erlang.erlang.«</2»,
              Ordering.isGE_iff_ne_lt, Ordering.isLT_iff_eq_lt, Int.compare_eq_lt, *]
        | some cutoff =>
          by_cases not_ready : now < cutoff
          · have result := unchanged
            simp [Elixir.Aikido.AI.Proxy.Routing.«do_transition/4», Term.getMapKeys, lookup_projection,
              RequestPhase.encoded, RequestEvent.encoded, pending_term, integer_option,

              Erlang.erlang.«>=/2», Erlang.erlang.«</2»,
              Ordering.isGE_iff_ne_lt, Ordering.isLT_iff_eq_lt, Int.compare_eq_lt, *]
          · cases pending : state.pending with
            | none =>
              have result := described_planning_has_framed_result config_fields fields state targets required budget now described accounted owned pending
              simp [Elixir.Aikido.AI.Proxy.Routing.«do_transition/4», Term.getMapKeys, lookup_projection,
                RequestPhase.encoded, RequestEvent.encoded, pending_term, integer_option,

                Erlang.erlang.«>=/2», Erlang.erlang.«</2»,
                Ordering.isGE_iff_ne_lt, Ordering.isLT_iff_eq_lt, Int.compare_eq_lt, *]
            | some value =>
              rcases value with ⟨ordinal, id⟩
              have result := unchanged
              simp [Elixir.Aikido.AI.Proxy.Routing.«do_transition/4», Term.getMapKeys, lookup_projection,
                RequestPhase.encoded, RequestEvent.encoded, pending_term, integer_option,

                Erlang.erlang.«>=/2», Erlang.erlang.«</2»,
                Ordering.isGE_iff_ne_lt, Ordering.isLT_iff_eq_lt, Int.compare_eq_lt, *]
      | commit request_id ordinal target =>
        cases pending : state.pending with
        | none =>
          have result := unchanged
          simp [Elixir.Aikido.AI.Proxy.Routing.«do_transition/4», Term.getMapKeys, lookup_projection,
            RequestPhase.encoded, RequestEvent.encoded, pending_term,

            Erlang.erlang.«>=/2»,
            Ordering.isGE_iff_ne_lt, Int.compare_eq_lt, *]
        | some value =>
          rcases value with ⟨active_ordinal, active_target⟩
          by_cases same_ordinal : ordinal = active_ordinal <;> by_cases same_target : target = active_target <;>
            by_cases same_request : Term.compare (Term.fuel state.request_id request_id) state.request_id request_id = .eq
          all_goals
            first
            | have matched : ordinal = active_ordinal ∧ target = active_target ∧
                  Term.compare (Term.fuel state.request_id request_id) state.request_id request_id = .eq := by simp_all
              have result := committing_has_framed_result fields state targets budget described accounted owned
              simpa [Elixir.Aikido.AI.Proxy.Routing.«do_transition/4», Term.getMapKeys, lookup_projection, fetch_projection,
                RequestPhase.encoded, RequestEvent.encoded, pending_term, integer_option,
                OutcomeValues.encoded, OutcomeValues.identity_fields, accepted_outcome,
                Erlang.erlang.«>=/2», Erlang.erlang.«</2», Erlang.erlang.«=:=/2», Erlang.erlang.«==/2», Erlang.erlang.«and/2»,
                Ordering.isGE_iff_ne_lt, Ordering.isLT_iff_eq_lt, Int.compare_eq_lt, *] using result
            | have result := unchanged
              simp [Elixir.Aikido.AI.Proxy.Routing.«do_transition/4», Term.getMapKeys, lookup_projection, fetch_projection,
                RequestPhase.encoded, RequestEvent.encoded, pending_term,

                Erlang.erlang.«>=/2», Erlang.erlang.«=:=/2», Erlang.erlang.«==/2», Erlang.erlang.«and/2»,
                Ordering.isGE_iff_ne_lt, Int.compare_eq_lt, *]
      | outcome observation =>
        cases pending : state.pending with
        | none =>
          have result := unchanged
          simp [Elixir.Aikido.AI.Proxy.Routing.«do_transition/4», Term.getMapKeys, lookup_projection,
            RequestPhase.encoded, RequestEvent.encoded, pending_term,
            OutcomeValues.encoded, OutcomeValues.identity_fields, accepted_outcome,
            Erlang.erlang.«>=/2»,
            Ordering.isGE_iff_ne_lt, Int.compare_eq_lt, *]
        | some value =>
          rcases value with ⟨active_ordinal, active_target⟩
          by_cases matched : observation.ordinal = active_ordinal ∧ observation.target = active_target ∧
              Term.compare (Term.fuel state.request_id observation.request) state.request_id observation.request = .eq
          · rcases matched with ⟨same_ordinal, same_target, same_request⟩
            apply matching_outcome_has_framed_result config_fields fields state targets required policy configured_policy observation budget now described accounted owned
            · simp_all
            · exact before
            · simpa [same_ordinal, same_target] using pending
            · simp [Erlang.erlang.«==/2», same_request]
          · by_cases same_ordinal : observation.ordinal = active_ordinal <;> by_cases same_target : observation.target = active_target <;>
              by_cases same_request : Term.compare (Term.fuel state.request_id observation.request) state.request_id observation.request = .eq
            all_goals
              simp [same_ordinal, same_target, same_request] at matched
            all_goals
              have result := unchanged
              simp [Elixir.Aikido.AI.Proxy.Routing.«do_transition/4», Term.getMapKeys, lookup_projection, fetch_projection,
                RequestPhase.encoded, RequestEvent.encoded, pending_term,
                OutcomeValues.encoded, OutcomeValues.identity_fields, accepted_outcome,
                Erlang.erlang.«>=/2», Erlang.erlang.«=:=/2», Erlang.erlang.«==/2», Erlang.erlang.«and/2»,
                Ordering.isGE_iff_ne_lt, Int.compare_eq_lt, *]

end AikidoProxyProof
