module

public import AikidoProxyProof.StateFields

@[expose] public section

set_option maxHeartbeats 4000000
set_option maxRecDepth 8192

namespace AikidoProxyProof
open Lynx

 theorem remove_through_preserves_string_ids (ids : List String) (target : String) :
    ∃ rest : List String,
      Elixir.Aikido.AI.Proxy.Routing.«remove_through/2» (Term.list (ids.map Term.atom)) (.atom target) =
        .ok (Term.list (rest.map Term.atom)) ∧ rest.Sublist ids := by
  induction ids with
  | nil => exact ⟨[], rfl, List.Sublist.slnil⟩
  | cons first tail ih =>
    by_cases hit : first = target
    · refine ⟨tail, ?_, (List.Sublist.refl tail).cons first⟩
      simp [Elixir.Aikido.AI.Proxy.Routing.«remove_through/2», Erlang.erlang.«=:=/2», hit]
    · obtain ⟨rest, dropped, ordered⟩ := ih
      refine ⟨rest, ?_, ordered.cons first⟩
      simpa [Elixir.Aikido.AI.Proxy.Routing.«remove_through/2», Erlang.erlang.«=:=/2», hit, Ne.symm hit] using dropped

 theorem reservation_preserves_described_accounting (state : StateValues) (fields : List (Term × Term))
    (target : String) (now original_budget : Int) (described : state.describes fields)
    (accounted : state.accounted original_budget) (available : 0 < state.remaining) (idle : state.pending = none) :
    ∃ (next : StateValues) (next_fields : List (Term × Term)),
      Elixir.Aikido.AI.Proxy.Routing.«reserve_target/4» (.map fields) (.integer (state.remaining - 1)) (.atom target) (.integer now) =
        .ok (.tuple #[.atom "ok", .map next_fields,
          Term.list [.tuple #[.atom "attempt", state.request_id, .integer (state.reservations + 1), .atom target, .integer state.deadline]]]) ∧
      next.describes next_fields ∧ next.accounted original_budget ∧
      next.deadline = state.deadline ∧ next.committed = state.committed ∧ next.ids.Sublist state.ids ∧
      next.request_id = state.request_id ∧ next.config_id = state.config_id ∧
      next.pending = some (state.reservations + 1, target) ∧
      next.remaining = state.remaining - 1 ∧ next.reservations = state.reservations + 1 := by
  obtain ⟨rest, dropped, ordered⟩ := remove_through_preserves_string_ids state.ids target
  let next : StateValues := { state with
    remaining := state.remaining - 1, reservations := state.reservations + 1,
    pending := some (state.reservations + 1, target), reserved_at := .integer now, wait_until := none,
    phase := .attempting, ids := rest }
  let next_fields := Term.mapPut (.atom "remaining_targets") (Term.list (rest.map Term.atom)) <|
    Term.mapPut (.atom "status") (.atom "attempting") <|
    Term.mapPut (.atom "wait_until") (.atom "nil") <|
    Term.mapPut (.atom "reserved_at") (.integer now) <|
    Term.mapPut (.atom "pending") (pending_term next.pending) <|
    Term.mapPut (.atom "reservations") (.integer next.reservations) <|
    Term.mapPut (.atom "remaining") (.integer next.remaining) fields
  refine ⟨next, next_fields, ?_, ?_, ?_, rfl, rfl, ordered, rfl, rfl, rfl, rfl, rfl⟩
  · rcases described with ⟨h0, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16⟩
    simp [Elixir.Aikido.AI.Proxy.Routing.«reserve_target/4», Term.getMapKeys, lookup_projection, key_presence,
      Erlang.maps.«update/3», next_fields, next, pending_term, dropped, h1, h2, h3, h4, h7, h8, h10, h13, h14]
  · simp_all [StateValues.describes, next, next_fields, pending_term, RequestPhase.encoded, integer_option]
  · simp [StateValues.accounted, idle] at accounted
    simp [StateValues.accounted, next]
    omega

end AikidoProxyProof
