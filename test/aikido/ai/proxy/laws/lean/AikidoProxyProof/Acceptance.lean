module

public import AikidoProxyProof.Accounting

@[expose] public section

set_option maxHeartbeats 4000000
set_option maxRecDepth 8192

namespace AikidoProxyProof
open Lynx

 def acceptance_state (fields : List (Term × Term)) (remaining reservations dispatched unknown deadline : Int)
    (cooldowns : List (Term × Term)) (usage : List Term) (pending : Term) : List (Term × Term) :=
  Term.mapPut (.atom "remaining") (.integer remaining) <|
  Term.mapPut (.atom "reservations") (.integer reservations) <|
  Term.mapPut (.atom "dispatches") (.integer dispatched) <|
  Term.mapPut (.atom "unknown_dispatches") (.integer unknown) <|
  Term.mapPut (.atom "deadline_at") (.integer deadline) <|
  Term.mapPut (.atom "pending") pending <|
  Term.mapPut (.atom "status") (.atom "attempting") <|
  Term.mapPut (.atom "last_outcome") (.atom "nil") <|
  Term.mapPut (.atom "cooldowns") (.map cooldowns) <|
  Term.mapPut (.atom "usage") (Term.list usage) fields

 def dispatch_flag : Option Bool → Term
  | none => .atom "nil"
  | some true => .atom "true"
  | some false => .atom "false"

 def usage_term : Option (List (Term × Term)) → Term
  | none => .atom "nil"
  | some fields => .map fields

 theorem append_proper_lists (left right : List Term) :
    Erlang.erlang.«++/2» (Term.list left) (Term.list right) = .ok (Term.list (left ++ right)) := by
  induction left with
  | nil => rfl
  | cons first tail ih => simp [Erlang.erlang.«++/2», ih]

 theorem append_single_value (left : List Term) (value : Term) :
    Erlang.erlang.«++/2» (Term.list left) (.cons value .nil) = .ok (Term.list (left ++ [value])) :=
  append_proper_lists left [value]

 def accepted_outcome (fields : List (Term × Term)) (target : Term) (kind : String)
    (cutoff : Option Int) (flag : Option Bool) (report : Option (List (Term × Term))) : List (Term × Term) :=
  Term.mapPut (.atom "target_id") target <|
  Term.mapPut (.atom "kind") (.atom kind) <|
  Term.mapPut (.atom "cooldown_until") (match cutoff with | none => .atom "nil" | some value => .integer value) <|
  Term.mapPut (.atom "dispatched?") (dispatch_flag flag) <|
  Term.mapPut (.atom "usage") (usage_term report) fields

 theorem acceptance_preserves_budget (config_fields state_fields outcome_fields : List (Term × Term))
    (targets target selected capacity_key : Term) (kind : String) (cutoff : Option Int) (flag : Option Bool)
    (cooldowns : List (Term × Term)) (usage : List Term) (pending : Term) (report : Option (List (Term × Term)))
    (remaining reservations dispatched unknown deadline previous : Int)
    (found : Elixir.Aikido.AI.Proxy.Routing.«find_target/2» targets target = .ok selected)
    (grouped : Elixir.Aikido.AI.Proxy.Routing.«group/1» selected = .ok capacity_key)
    (observed : Elixir.Map.«get/3» (.map cooldowns) capacity_key (.integer (-1)) = .ok (.integer previous)) :
    ∃ next : List (Term × Term),
      Elixir.Aikido.AI.Proxy.Routing.«accept_outcome/3»
        (.map (Term.mapPut (.atom "targets") targets config_fields))
        (.map (acceptance_state state_fields remaining reservations dispatched unknown deadline cooldowns usage pending))
        (.map (accepted_outcome outcome_fields target kind cutoff flag report)) = .ok (.map next) ∧
      Term.mapLookup next (.atom "remaining") = some (.integer remaining) ∧
      Term.mapLookup next (.atom "reservations") = some (.integer reservations) ∧
      Term.mapLookup next (.atom "deadline_at") = some (.integer deadline) ∧
      Term.mapLookup next (.atom "dispatches") = some (.integer (dispatched + if flag = some true then 1 else 0)) ∧
      Term.mapLookup next (.atom "unknown_dispatches") = some (.integer (unknown + if flag = none then 1 else 0)) ∧
      Term.mapLookup next (.atom "committed?") = Term.mapLookup state_fields (.atom "committed?") ∧
      Term.mapLookup next (.atom "pending") = some (.atom "nil") ∧
      Term.mapLookup next (.atom "usage") = some (Term.list (usage ++ match report with | none => [] | some fields => [.map fields])) := by
  cases cutoff with
  | none =>
    by_cases rate : kind = "rate_limited" <;> by_cases quota : kind = "quota_exhausted"
    all_goals try (cases rate; cases quota)
    all_goals
      by_cases increased : previous < deadline
    all_goals
      cases flag with
      | none =>
        cases report <;> simp [Elixir.Aikido.AI.Proxy.Routing.«accept_outcome/3», acceptance_state, accepted_outcome, dispatch_flag, usage_term, append_single_value,
          Term.getMapKeys, lookup_projection, key_presence,
          Erlang.maps.«update/3», Erlang.maps.«put/3», Erlang.erlang.«==/2»,
          Elixir.Aikido.AI.Proxy.Routing.«merge_cutoff/2», Erlang.erlang.«>/2», Ordering.isGT_iff_eq_gt, Int.compare_eq_gt, *]
      | some value =>
        cases value <;> cases report <;>
          simp [Elixir.Aikido.AI.Proxy.Routing.«accept_outcome/3», acceptance_state, accepted_outcome, dispatch_flag, usage_term, append_single_value,
            Term.getMapKeys, lookup_projection, key_presence,
            Erlang.maps.«update/3», Erlang.maps.«put/3», Erlang.erlang.«==/2»,
            Elixir.Aikido.AI.Proxy.Routing.«merge_cutoff/2», Erlang.erlang.«>/2», Ordering.isGT_iff_eq_gt, Int.compare_eq_gt, *]
  | some value =>
    by_cases increased : previous < value
    all_goals
      cases flag with
      | none =>
        cases report <;> simp [Elixir.Aikido.AI.Proxy.Routing.«accept_outcome/3», acceptance_state, accepted_outcome, dispatch_flag, usage_term, append_single_value,
          Term.getMapKeys, lookup_projection, key_presence,
          Erlang.maps.«update/3», Erlang.maps.«put/3», Erlang.erlang.«==/2»,
          Elixir.Aikido.AI.Proxy.Routing.«merge_cutoff/2», Erlang.erlang.«>/2», Ordering.isGT_iff_eq_gt, Int.compare_eq_gt, *]
      | some b =>
        cases b <;> cases report <;>
          simp [Elixir.Aikido.AI.Proxy.Routing.«accept_outcome/3», acceptance_state, accepted_outcome, dispatch_flag, usage_term, append_single_value,
            Term.getMapKeys, lookup_projection, key_presence,
            Erlang.maps.«update/3», Erlang.maps.«put/3», Erlang.erlang.«==/2»,
            Elixir.Aikido.AI.Proxy.Routing.«merge_cutoff/2», Erlang.erlang.«>/2», Ordering.isGT_iff_eq_gt, Int.compare_eq_gt, *]

end AikidoProxyProof
