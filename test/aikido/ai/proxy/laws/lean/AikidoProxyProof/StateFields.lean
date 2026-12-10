module

public import AikidoProxyProof.Initialization
public import AikidoProxyProof.Acceptance
public import AikidoProxyProof.MapBindings

@[expose] public section

namespace AikidoProxyProof
open Lynx

inductive RequestPhase where
  | ready | attempting | terminal

def RequestPhase.encoded : RequestPhase → Term
  | .ready => .atom "ready"
  | .attempting => .atom "attempting"
  | .terminal => .atom "terminal"

def pending_term : Option (Int × String) → Term
  | none => .atom "nil"
  | some (ordinal, id) => .tuple #[.integer ordinal, .atom id]

structure StateValues where
  config_id : Term
  request_id : Term
  deadline : Int
  remaining : Int
  reservations : Int
  dispatches : Int
  unknown : Int
  pending : Option (Int × String)
  phase : RequestPhase
  committed : Bool
  ids : List String
  cooldowns : List (Term × Int)
  usage : List Term
  wait_until : Option Int
  reserved_at : Term
  result : Term
  last_outcome : Term

def StateValues.describes (state : StateValues) (fields : List (Term × Term)) : Prop :=
  Term.mapLookup fields (.atom "config_id") = some state.config_id ∧
  Term.mapLookup fields (.atom "request_id") = some state.request_id ∧
  Term.mapLookup fields (.atom "deadline_at") = some (.integer state.deadline) ∧
  Term.mapLookup fields (.atom "remaining") = some (.integer state.remaining) ∧
  Term.mapLookup fields (.atom "reservations") = some (.integer state.reservations) ∧
  Term.mapLookup fields (.atom "dispatches") = some (.integer state.dispatches) ∧
  Term.mapLookup fields (.atom "unknown_dispatches") = some (.integer state.unknown) ∧
  Term.mapLookup fields (.atom "pending") = some (pending_term state.pending) ∧
  Term.mapLookup fields (.atom "status") = some state.phase.encoded ∧
  Term.mapLookup fields (.atom "committed?") = some (boolean_term state.committed) ∧
  Term.mapLookup fields (.atom "remaining_targets") = some (Term.list (state.ids.map Term.atom)) ∧
  Term.mapLookup fields (.atom "cooldowns") = some (encoded_cooldowns state.cooldowns) ∧
  Term.mapLookup fields (.atom "usage") = some (Term.list state.usage) ∧
  Term.mapLookup fields (.atom "wait_until") = some (integer_option state.wait_until) ∧
  Term.mapLookup fields (.atom "reserved_at") = some state.reserved_at ∧
  Term.mapLookup fields (.atom "result") = some state.result ∧
  Term.mapLookup fields (.atom "last_outcome") = some state.last_outcome

def StateValues.accounted (state : StateValues) (original_budget : Int) : Prop :=
  0 ≤ state.remaining ∧ 0 ≤ state.reservations ∧ 0 ≤ state.dispatches ∧ 0 ≤ state.unknown ∧
  state.remaining + state.reservations = original_budget ∧
  state.dispatches + state.unknown + (if state.pending.isSome then 1 else 0) ≤ state.reservations

theorem described_state_has_integer_budget (state : StateValues) (fields : List (Term × Term))
    (described : state.describes fields) :
    Term.mapLookup fields (.atom "remaining") = some (.integer state.remaining) ∧
    Term.mapLookup fields (.atom "reservations") = some (.integer state.reservations) := by
  rcases described with ⟨_, _, _, remaining, reservations, _⟩
  exact ⟨remaining, reservations⟩

theorem accounted_state_is_bounded (state : StateValues) (original_budget : Int)
    (accounted : state.accounted original_budget) :
    state.reservations ≤ original_budget ∧ state.dispatches + state.unknown ≤ original_budget := by
  simp only [StateValues.accounted] at accounted
  split at accounted <;> omega

end AikidoProxyProof
