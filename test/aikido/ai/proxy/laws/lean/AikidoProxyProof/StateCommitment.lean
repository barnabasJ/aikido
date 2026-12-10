module

public import AikidoProxyProof.Events

@[expose] public section

namespace AikidoProxyProof
open Lynx

 theorem committing_has_framed_result (fields : List (Term × Term)) (state : StateValues)
    (targets : List TargetFields) (budget : Int) (described : state.describes fields)
    (accounted : state.accounted budget) (owned : state.belongs_to targets) :
    framed_result (do
      let changed ← Erlang.maps.«update/3» (.atom "committed?") (.atom "true") (.map fields)
      pure (.tuple #[.atom "ok", changed, .nil])) state targets budget := by
  let next : StateValues := { state with committed := true }
  let next_fields := Term.mapPut (.atom "committed?") (.atom "true") fields
  have committed := described.2.2.2.2.2.2.2.2.2.1
  refine ⟨next, next_fields, [], ?_, ?_, accounted, owned, rfl, rfl, rfl, (fun _ => rfl), Int.le_refl _, Int.le_refl _⟩
  · simp [update_present_binding fields (.atom "committed?") (.atom "true") (boolean_term state.committed) committed,
      next_fields]
  · simp_all [StateValues.describes, next, next_fields, boolean_term]

end AikidoProxyProof
