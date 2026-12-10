module

public import Elixir.Aikido.AI.Proxy.Routing
public import Lynx.Modules.Erlang.erlang
public import Lynx.Modules.Erlang.maps

@[expose] public section

namespace AikidoProxyProof
open Lynx

 theorem remove_through_returns_a_list (ids : List Term) (target : Term) :
    ∃ rest : List Term, Elixir.Aikido.AI.Proxy.Routing.«remove_through/2» (Term.list ids) target = .ok (Term.list rest) := by
  induction ids with
  | nil => exact ⟨[], rfl⟩
  | cons first tail ih =>
    by_cases hit : Term.compareExact (Term.fuel target first) target first = .eq
    · exact ⟨tail, by simp [Elixir.Aikido.AI.Proxy.Routing.«remove_through/2», Erlang.erlang.«=:=/2», hit]⟩
    · obtain ⟨rest, reduced⟩ := ih
      exact ⟨rest, by simp [Elixir.Aikido.AI.Proxy.Routing.«remove_through/2», Erlang.erlang.«=:=/2», hit, reduced]⟩

 theorem lookup_projection (items : List (Term × Term)) (key : Term) :
    Option.map Prod.snd (List.find? (fun entry =>
      decide (Term.compareExact (Term.fuel key entry.1) key entry.1 = .eq)) items) =
      Term.mapLookup items key := by
  simp only [Term.mapLookup, Term.equalExact_eq_decide]

 theorem fetch_projection (items : List (Term × Term)) (key : Term) :
    Erlang.erlang.«map_get/2» key (.map items) =
    (match Term.mapLookup items key with
      | some value => Except.ok value
      | none => Except.error (Lynx.Exception.error (.tuple #[.atom "badkey", key]))) := by
  simp only [Erlang.erlang.«map_get/2», Term.mapLookup, Term.equalExact_eq_decide]
  generalize selected : List.find? (fun entry => decide (Term.compareExact (Term.fuel key entry.1) key entry.1 = .eq)) items = found
  cases found <;> rfl

 theorem key_presence (items : List (Term × Term)) (key : Term) :
    (List.find? (fun entry => decide (Term.compareExact (Term.fuel key entry.1) key entry.1 = .eq)) items).isSome =
      (Term.mapLookup items key).isSome := by
  simp [Term.mapLookup, Term.equalExact_eq_decide]

 def prepared (fields : List (Term × Term)) (request : Term) (ids : List Term)
    (remaining reservations deadline : Int) : List (Term × Term) :=
  Term.mapPut (.atom "remaining") (.integer remaining) <|
  Term.mapPut (.atom "reservations") (.integer reservations) <|
  Term.mapPut (.atom "pending") (.atom "nil") <|
  Term.mapPut (.atom "reserved_at") (.atom "nil") <|
  Term.mapPut (.atom "wait_until") (.atom "nil") <|
  Term.mapPut (.atom "status") (.atom "ready") <|
  Term.mapPut (.atom "remaining_targets") (Term.list ids) <|
  Term.mapPut (.atom "request_id") request <|
  Term.mapPut (.atom "deadline_at") (.integer deadline) fields

 theorem reservation_preserves_accounting (fields : List (Term × Term)) (request target : Term)
    (ids : List Term) (remaining reservations deadline now : Int) :
    ∃ next : List (Term × Term),
      Elixir.Aikido.AI.Proxy.Routing.«reserve_target/4»
        (.map (prepared fields request ids remaining reservations deadline))
        (.integer (remaining - 1)) target (.integer now) =
          .ok (.tuple #[.atom "ok", .map next,
            Term.list [.tuple #[.atom "attempt", request, .integer (reservations + 1), target, .integer deadline]]]) ∧
      Term.mapLookup next (.atom "remaining") = some (.integer (remaining - 1)) ∧
      Term.mapLookup next (.atom "reservations") = some (.integer (reservations + 1)) ∧
      Term.mapLookup next (.atom "deadline_at") = some (.integer deadline) ∧
      Term.mapLookup next (.atom "dispatches") = Term.mapLookup fields (.atom "dispatches") ∧
      Term.mapLookup next (.atom "unknown_dispatches") = Term.mapLookup fields (.atom "unknown_dispatches") ∧
      Term.mapLookup next (.atom "committed?") = Term.mapLookup fields (.atom "committed?") ∧
      (remaining - 1) + (reservations + 1) = remaining + reservations := by
  obtain ⟨rest, dropped⟩ := remove_through_returns_a_list ids target
  let before := prepared fields request ids remaining reservations deadline
  let next := Term.mapPut (.atom "remaining_targets") (Term.list rest) <|
    Term.mapPut (.atom "status") (.atom "attempting") <|
    Term.mapPut (.atom "wait_until") (.atom "nil") <|
    Term.mapPut (.atom "reserved_at") (.integer now) <|
    Term.mapPut (.atom "pending") (.tuple #[.integer (reservations + 1), target]) <|
    Term.mapPut (.atom "reservations") (.integer (reservations + 1)) <|
    Term.mapPut (.atom "remaining") (.integer (remaining - 1)) before
  refine ⟨next, ?_, ?_⟩
  · simp [Elixir.Aikido.AI.Proxy.Routing.«reserve_target/4», prepared, before, next,
      Term.getMapKeys, lookup_projection, key_presence,
      Erlang.maps.«update/3», dropped]
  · simp [next, before, prepared]
    omega

end AikidoProxyProof
