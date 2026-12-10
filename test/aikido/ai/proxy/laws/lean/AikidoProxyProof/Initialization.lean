module

public import AikidoProxyProof.Planning

@[expose] public section

set_option maxHeartbeats 4000000
set_option maxRecDepth 8192

namespace AikidoProxyProof
open Lynx

 def configured (fields policy_fields : List (Term × Term)) (id name : Term)
    (targets : List TargetFields) (required : List Term) (budget : Int) : Term := .map <|
  Term.mapPut (.atom "__struct__") (.atom "Elixir.Aikido.AI.Proxy.Config") <|
  Term.mapPut (.atom "id") id <|
  Term.mapPut (.atom "name") name <|
  Term.mapPut (.atom "targets") (encoded_targets targets) <|
  Term.mapPut (.atom "required_capabilities") (Term.list required) <|
  Term.mapPut (.atom "policy") (.map (Term.mapPut (.atom "max_attempts") (.integer budget) policy_fields)) fields

 theorem initialization_is_defined_and_uses_original_budget (fields policy_fields : List (Term × Term)) (id name request : Term)
    (targets : List TargetFields) (required : List Term) (budget deadline : Int) :
    ∃ next : List (Term × Term),
      Elixir.Aikido.AI.Proxy.Routing.«initial/3» (configured fields policy_fields id name targets required budget)
        request (.integer deadline) = .ok (.map next) ∧
      Term.mapLookup next (.atom "remaining") = some (.integer budget) ∧
      Term.mapLookup next (.atom "reservations") = some (.integer 0) ∧
      Term.mapLookup next (.atom "dispatches") = some (.integer 0) ∧
      Term.mapLookup next (.atom "unknown_dispatches") = some (.integer 0) ∧
      Term.mapLookup next (.atom "deadline_at") = some (.integer deadline) ∧
      Term.mapLookup next (.atom "pending") = some (.atom "nil") ∧
      Term.mapLookup next (.atom "committed?") = some (.atom "false") ∧
      Term.mapLookup next (.atom "remaining_targets") = some (Term.list (targets.map (fun target => Term.atom target.id))) := by
  simp [Elixir.Aikido.AI.Proxy.Routing.«initial/3», configured,
    Elixir.Aikido.AI.Proxy.Config.«identity/1», Term.getMapKeys, lookup_projection,
    target_ids_are_configured_ids]
  simp [Term.mapLookup, Term.equalExact_eq_decide]

end AikidoProxyProof
