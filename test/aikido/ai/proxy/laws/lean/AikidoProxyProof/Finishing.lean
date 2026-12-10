module

public import AikidoProxyProof.Accounting

@[expose] public section

namespace AikidoProxyProof
open Lynx

 def finishing_state (fields : List (Term × Term)) (remaining reservations dispatched unknown deadline : Int)
    (pending : Option (Int × String)) : List (Term × Term) :=
  Term.mapPut (.atom "remaining") (.integer remaining) <|
  Term.mapPut (.atom "reservations") (.integer reservations) <|
  Term.mapPut (.atom "dispatches") (.integer dispatched) <|
  Term.mapPut (.atom "unknown_dispatches") (.integer unknown) <|
  Term.mapPut (.atom "deadline_at") (.integer deadline) <|
  Term.mapPut (.atom "pending") (match pending with | none => .atom "nil" | some (ordinal, id) => .tuple #[.integer ordinal, .atom id]) <|
  Term.mapPut (.atom "status") (.atom "ready") <|
  Term.mapPut (.atom "result") (.atom "nil") fields

 theorem finishing_preserves_accounting (fields : List (Term × Term))
    (remaining reservations dispatched unknown deadline : Int) (pending : Option (Int × String)) (result : Term) :
    ∃ next : List (Term × Term),
      Elixir.Aikido.AI.Proxy.Routing.«finish/2»
        (.map (finishing_state fields remaining reservations dispatched unknown deadline pending)) result =
          .ok (.tuple #[.atom "ok", .map next, Term.list [.tuple #[.atom "finish", result]]]) ∧
      Term.mapLookup next (.atom "remaining") = some (.integer remaining) ∧
      Term.mapLookup next (.atom "reservations") = some (.integer reservations) ∧
      Term.mapLookup next (.atom "deadline_at") = some (.integer deadline) ∧
      Term.mapLookup next (.atom "dispatches") = some (.integer dispatched) ∧
      Term.mapLookup next (.atom "unknown_dispatches") = some (.integer (unknown + if pending.isSome then 1 else 0)) ∧
      Term.mapLookup next (.atom "committed?") = Term.mapLookup fields (.atom "committed?") ∧
      Term.mapLookup next (.atom "pending") = some (.atom "nil") ∧
      Term.mapLookup next (.atom "status") = some (.atom "terminal") := by
  cases pending with
  | none =>
    simp [Elixir.Aikido.AI.Proxy.Routing.«finish/2», finishing_state, Term.getMapKeys,
      lookup_projection, key_presence, Erlang.maps.«update/3», Erlang.erlang.«==/2»]
  | some value =>
    rcases value with ⟨ordinal, id⟩
    simp [Elixir.Aikido.AI.Proxy.Routing.«finish/2», finishing_state, Term.getMapKeys,
      lookup_projection, key_presence, Erlang.maps.«update/3», Erlang.erlang.«==/2»]

 theorem finishing_does_not_exceed_reservations (dispatched unknown reservations : Int)
    (pending : Option (Int × String))
    (accounted : dispatched + unknown + (if pending.isSome then 1 else 0) ≤ reservations) :
    dispatched + (unknown + if pending.isSome then 1 else 0) ≤ reservations := by omega

end AikidoProxyProof
