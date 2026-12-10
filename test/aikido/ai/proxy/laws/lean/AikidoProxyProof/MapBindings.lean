module

public import AikidoProxyProof.Accounting

@[expose] public section

namespace AikidoProxyProof
open Lynx

 theorem rebinding_existing_value (fields : List (Term × Term)) (key value : Term)
    (present : Term.mapLookup fields key = some value) : Term.mapPut key value fields = fields := by
  induction fields with
  | nil => simp [Term.mapLookup] at present
  | cons first tail ih =>
    by_cases hit : Term.compareExact (Term.fuel key first.1) key first.1 = .eq
    · have selected : first.2 = value := by
        simpa [Term.mapLookup, Term.equalExact_eq_decide, hit] using present
      simp [Term.mapPut, Term.equalExact_eq_decide, hit, ←selected]
    · have later : Term.mapLookup tail key = some value := by
        simpa [Term.mapLookup, Term.equalExact_eq_decide, hit] using present
      simp [Term.mapPut, Term.equalExact_eq_decide, hit, ih later]

 theorem update_present_binding (fields : List (Term × Term)) (key value previous : Term)
    (present : Term.mapLookup fields key = some previous) :
    Erlang.maps.«update/3» key value (.map fields) = .ok (.map (Term.mapPut key value fields)) := by
  apply Erlang.maps.update_of_getMapKeys (found := previous)
  simp [Term.getMapKeys_single, present]

end AikidoProxyProof
