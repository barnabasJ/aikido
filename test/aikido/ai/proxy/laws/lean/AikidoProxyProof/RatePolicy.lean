module

public import AikidoProxyProof.StatePlanning

@[expose] public section

set_option maxHeartbeats 4000000
set_option maxRecDepth 8192

namespace AikidoProxyProof
open Lynx

 structure RetryPolicy where
  fields : List (Term × Term)
  threshold : Int
  backoff : Int
  threshold_present : Term.mapLookup fields (.atom "rate_limit_fallback_after_ms") = some (.integer threshold)
  backoff_present : Term.mapLookup fields (.atom "rate_limit_backoff_ms") = some (.integer backoff)

 def RetryPolicy.encoded (policy : RetryPolicy) : Term := .map policy.fields

 def RetryPolicy.with_budget (policy : RetryPolicy) (budget : Int) : RetryPolicy where
  fields := Term.mapPut (.atom "max_attempts") (.integer budget) policy.fields
  threshold := policy.threshold
  backoff := policy.backoff
  threshold_present := by simp [policy.threshold_present]
  backoff_present := by simp [policy.backoff_present]

 def RetryPolicy.from_fields (fields : List (Term × Term)) (threshold backoff : Int) : RetryPolicy where
  fields := Term.mapPut (.atom "rate_limit_fallback_after_ms") (.integer threshold) <|
    Term.mapPut (.atom "rate_limit_backoff_ms") (.integer backoff) fields
  threshold := threshold
  backoff := backoff
  threshold_present := by simp
  backoff_present := by simp

 theorem retry_decision_is_defined (remaining cutoff deadline threshold now : Int) (ready : Bool) :
    ∃ choice : Bool,
      Elixir.Aikido.AI.Proxy.Routing.«retry_current_target?/6» (.integer remaining) (.integer cutoff)
        (.integer deadline) (.integer threshold) (.integer now) (boolean_term ready) = .ok (boolean_term choice) := by
  cases ready <;> by_cases enough : 0 < remaining <;> by_cases before : cutoff < deadline <;>
    by_cases short : cutoff - now ≤ threshold <;> by_cases longer : threshold < cutoff - now
  all_goals
    simp [Elixir.Aikido.AI.Proxy.Routing.«retry_current_target?/6», boolean_term,
      Erlang.erlang.«>/2», Erlang.erlang.«</2», Erlang.erlang.«=</2»,
      Ordering.isGT_iff_eq_gt, Ordering.isLT_iff_eq_lt, Ordering.isLE_iff_ne_gt,
      Int.compare_eq_gt, Int.compare_eq_lt, enough, before, longer] <;> omega

end AikidoProxyProof
