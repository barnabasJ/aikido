module

public import AikidoProxyProof.StateAcceptance

@[expose] public section

namespace AikidoProxyProof
open Lynx

 structure OutcomeValues where
  fields : List (Term × Term)
  request : Term
  ordinal : Int
  target : String
  kind : String
  cutoff : Option Int
  flag : Option Bool
  report : Option (List (Term × Term))

 def OutcomeValues.identity_fields (outcome : OutcomeValues) : List (Term × Term) :=
  Term.mapPut (.atom "__struct__") (.atom "Elixir.Aikido.AI.Proxy.Outcome") <|
  Term.mapPut (.atom "request_id") outcome.request <|
  Term.mapPut (.atom "attempt") (.integer outcome.ordinal) outcome.fields

 def OutcomeValues.encoded (outcome : OutcomeValues) : Term := .map <|
  accepted_outcome outcome.identity_fields (.atom outcome.target) outcome.kind outcome.cutoff outcome.flag outcome.report

 inductive RequestEvent where
  | advance | cancel | irrelevant
  | commit (request : Term) (ordinal : Int) (target : String)
  | outcome (observation : OutcomeValues)

 def RequestEvent.encoded : RequestEvent → Term
  | .advance => .atom "advance"
  | .cancel => .atom "cancel"
  | .irrelevant => .atom "irrelevant"
  | .commit request ordinal target => .tuple #[.atom "commit", request, .integer ordinal, .atom target]
  | .outcome observation => observation.encoded

 theorem preservation_is_transitive (before middle next : StateValues)
    (first : middle.preserves before) (second : next.preserves middle) : next.preserves before := by
  rcases first with ⟨r1, c1, d1, k1, b1, n1⟩
  rcases second with ⟨r2, c2, d2, k2, b2, n2⟩
  exact ⟨r2.trans r1, c2.trans c1, d2.trans d1, (fun committed => k2 (k1 committed)), Int.le_trans b2 b1, Int.le_trans n1 n2⟩

 theorem framed_result_transfers (value : Except Exception Term) (before middle : StateValues)
    (targets : List TargetFields) (budget : Int) (preserved : middle.preserves before)
    (result : framed_result value middle targets budget) : framed_result value before targets budget := by
  obtain ⟨next, fields, effects, native, shape, accounting, owned, frame⟩ := result
  exact ⟨next, fields, effects, native, shape, accounting, owned, preservation_is_transitive before middle next preserved frame⟩

 theorem unchanged_state_has_framed_result (fields : List (Term × Term)) (state : StateValues)
    (targets : List TargetFields) (budget : Int) (described : state.describes fields)
    (accounted : state.accounted budget) (owned : state.belongs_to targets) :
    framed_result (.ok (.tuple #[.atom "ok", .map fields, .nil])) state targets budget :=
  ⟨state, fields, [], rfl, described, accounted, owned, rfl, rfl, rfl, (fun value => value), Int.le_refl _, Int.le_refl _⟩

end AikidoProxyProof
