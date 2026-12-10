module

public import AikidoProxyProof.RatePlanner

@[expose] public section

set_option maxHeartbeats 4000000
set_option maxRecDepth 8192

namespace AikidoProxyProof
open Lynx

 theorem matching_outcome_has_framed_result (config_fields fields : List (Term × Term)) (state : StateValues)
    (targets : List TargetFields) (required : List Term) (policy : RetryPolicy)
    (configured_policy : Term.mapLookup config_fields (.atom "policy") = some policy.encoded) (outcome : OutcomeValues) (budget now : Int)
    (described : state.describes fields) (accounted : state.accounted budget) (owned : state.belongs_to targets)
    (active : state.phase ≠ .terminal) (before : now < state.deadline)
    (pending : state.pending = some (outcome.ordinal, outcome.target))
    (request_matches : Erlang.erlang.«==/2» state.request_id outcome.request = .ok (.atom "true")) :
    framed_result (Elixir.Aikido.AI.Proxy.Routing.«do_transition/4» (planning_config config_fields targets required)
      (.map fields) outcome.encoded (.integer now)) state targets budget := by
  obtain ⟨next, next_fields, accepted, shape, accounting, ownership, preserved, idle⟩ :=
    acceptance_preserves_described_accounting config_fields fields outcome.identity_fields state targets required
      outcome.ordinal outcome.target outcome.kind outcome.cutoff outcome.flag outcome.report budget described accounted owned pending
  have deadline := described.2.2.1
  have current := described.2.2.2.2.2.2.2.1
  have request := described.2.1
  have status := described.2.2.2.2.2.2.2.2.1
  have commitment := shape.2.2.2.2.2.2.2.2.2.1
  have time_preserved := preserved.2.2.1
  have matched_request : Term.compare (Term.fuel state.request_id outcome.request) state.request_id outcome.request = .eq := by
    simpa [Erlang.erlang.«==/2»] using request_matches
  simp only [OutcomeValues.identity_fields, accepted_outcome] at accepted
  cases phase : state.phase
  all_goals try exact False.elim (active phase)
  all_goals
    by_cases success : outcome.kind = "success"
    · simp only [success] at accepted
      have result := framed_result_transfers _ state next targets budget preserved
        (finishing_has_framed_result next_fields next targets budget (.atom "success") shape accounting)
      simp [Elixir.Aikido.AI.Proxy.Routing.«do_transition/4», Term.getMapKeys, lookup_projection,
        fetch_projection, RequestPhase.encoded, pending_term,
        OutcomeValues.encoded, OutcomeValues.identity_fields, accepted_outcome,
        Erlang.erlang.«>=/2», Erlang.erlang.«=:=/2», Erlang.erlang.«==/2», Erlang.erlang.«and/2»,
        Ordering.isGE_iff_ne_lt, Int.compare_eq_lt,
        *]
    · cases committed : next.committed with
      | true =>
        have result := framed_result_transfers _ state next targets budget preserved
          (finishing_has_framed_result next_fields next targets budget (.atom "partial_output") shape accounting)
        simp [Elixir.Aikido.AI.Proxy.Routing.«do_transition/4», Term.getMapKeys, lookup_projection,
          fetch_projection, RequestPhase.encoded, pending_term,
          OutcomeValues.encoded, OutcomeValues.identity_fields, accepted_outcome,
          Erlang.erlang.«>=/2», Erlang.erlang.«=:=/2», Erlang.erlang.«==/2», Erlang.erlang.«/=/2», Erlang.erlang.«and/2»,
          Ordering.isGE_iff_ne_lt, Int.compare_eq_lt,
          boolean_term, Elixir.Aikido.AI.Proxy.Failure.«replay?/1», *]
      | false =>
        by_cases rate : outcome.kind = "rate_limited"
        · simp only [rate] at accepted
          have result := framed_result_transfers _ state next targets budget preserved
            (rate_limit_has_framed_result config_fields next_fields next targets required outcome policy budget now
              shape accounting ownership idle configured_policy (owned outcome.ordinal outcome.target pending))
          simp only [OutcomeValues.encoded, OutcomeValues.identity_fields, accepted_outcome, rate] at result
          simp [Elixir.Aikido.AI.Proxy.Routing.«do_transition/4», Term.getMapKeys, lookup_projection,
            fetch_projection, RequestPhase.encoded, pending_term,
            OutcomeValues.encoded, OutcomeValues.identity_fields, accepted_outcome,
            Erlang.erlang.«>=/2», Erlang.erlang.«=:=/2», Erlang.erlang.«==/2», Erlang.erlang.«/=/2», Erlang.erlang.«and/2»,
            Ordering.isGE_iff_ne_lt, Int.compare_eq_lt,
            boolean_term, *]
        · by_cases quota : outcome.kind = "quota_exhausted"
          all_goals
            try simp only [quota] at accepted
            first
            | have replay : outcome.kind = "quota_exhausted" := by simp_all
              have result := framed_result_transfers _ state next targets budget preserved
                (described_planning_has_framed_result config_fields next_fields next targets required budget now shape accounting ownership idle)
              simp [Elixir.Aikido.AI.Proxy.Routing.«do_transition/4», Term.getMapKeys, lookup_projection,
                fetch_projection, RequestPhase.encoded, pending_term,
                OutcomeValues.encoded, OutcomeValues.identity_fields, accepted_outcome,
                Erlang.erlang.«>=/2», Erlang.erlang.«=:=/2», Erlang.erlang.«==/2», Erlang.erlang.«/=/2», Erlang.erlang.«and/2»,
                Ordering.isGE_iff_ne_lt, Int.compare_eq_lt,
                boolean_term, Elixir.Aikido.AI.Proxy.Failure.«replay?/1», *]
            | have result := framed_result_transfers _ state next targets budget preserved
                (finishing_has_framed_result next_fields next targets budget (.atom "failed") shape accounting)
              simp [Elixir.Aikido.AI.Proxy.Routing.«do_transition/4», Term.getMapKeys, lookup_projection,
                fetch_projection, RequestPhase.encoded, pending_term,
                OutcomeValues.encoded, OutcomeValues.identity_fields, accepted_outcome,
                Erlang.erlang.«>=/2», Erlang.erlang.«=:=/2», Erlang.erlang.«==/2», Erlang.erlang.«/=/2», Erlang.erlang.«and/2»,
                Ordering.isGE_iff_ne_lt, Int.compare_eq_lt,
                boolean_term, Elixir.Aikido.AI.Proxy.Failure.«replay?/1», *]
end AikidoProxyProof
