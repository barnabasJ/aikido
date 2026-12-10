module

public import AikidoProxyProof.StateFields

@[expose] public section

set_option maxHeartbeats 4000000
set_option maxRecDepth 8192

namespace AikidoProxyProof
open Lynx

 theorem finish_preserves_described_accounting (state : StateValues) (fields : List (Term × Term))
    (result : Term) (original_budget : Int) (described : state.describes fields)
    (accounted : state.accounted original_budget) :
    ∃ (next : StateValues) (next_fields : List (Term × Term)),
      Elixir.Aikido.AI.Proxy.Routing.«finish/2» (.map fields) result =
        .ok (.tuple #[.atom "ok", .map next_fields, Term.list [.tuple #[.atom "finish", result]]]) ∧
      next.describes next_fields ∧ next.accounted original_budget ∧
      next.deadline = state.deadline ∧ next.committed = state.committed ∧ next.phase = .terminal ∧
      next.request_id = state.request_id ∧ next.config_id = state.config_id ∧ next.pending = none ∧ next.ids = state.ids ∧ next.remaining = state.remaining ∧ next.reservations = state.reservations := by
  let next : StateValues := { state with
    pending := none, phase := .terminal, result := result,
    unknown := state.unknown + if state.pending.isSome then 1 else 0 }
  let next_fields := Term.mapPut (.atom "unknown_dispatches") (.integer next.unknown) <|
    Term.mapPut (.atom "pending") (.atom "nil") <|
    Term.mapPut (.atom "result") result <|
    Term.mapPut (.atom "status") (.atom "terminal") fields
  refine ⟨next, next_fields, ?_, ?_, ?_, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩
  · rcases described with ⟨h0, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16⟩
    cases pending : state.pending with
    | none =>
      simp [Elixir.Aikido.AI.Proxy.Routing.«finish/2», Term.getMapKeys, lookup_projection, key_presence,
        Erlang.maps.«update/3», next_fields, next, pending_term, pending, h6, h7, h8, h15]
    | some value =>
      rcases value with ⟨ordinal, id⟩
      simp [Elixir.Aikido.AI.Proxy.Routing.«finish/2», Term.getMapKeys, lookup_projection, key_presence,
        Erlang.maps.«update/3», Erlang.erlang.«==/2», next_fields, next, pending_term, pending, h6, h7, h8, h15]
  · simp_all [StateValues.describes, next, next_fields, pending_term, RequestPhase.encoded]
  · simp only [StateValues.accounted] at accounted ⊢
    cases pending : state.pending <;> simp [next, pending] at * <;> omega

end AikidoProxyProof
