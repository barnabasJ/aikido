module

public import AikidoProxyProof.Candidates

@[expose] public section

namespace AikidoProxyProof
open Lynx

 def integer_bindings (entries : List (Term × Int)) : List (Term × Term) :=
  entries.map (fun entry => (entry.1, Term.integer entry.2))

 def bind_integer (key : Term) (value : Int) : List (Term × Int) → List (Term × Int)
  | [] => [(key, value)]
  | first :: rest =>
    if Term.equalExact (Term.fuel key first.1) key first.1 then (first.1, value) :: rest
    else first :: bind_integer key value rest

 theorem binding_integer_preserves_encoding (entries : List (Term × Int)) (key : Term) (value : Int) :
    Term.mapPut key (.integer value) (integer_bindings entries) = integer_bindings (bind_integer key value entries) := by
  induction entries with
  | nil => rfl
  | cons first tail ih =>
    by_cases hit : Term.compareExact (Term.fuel key first.1) key first.1 = .eq
    · simp [Term.mapPut, integer_bindings, bind_integer, Term.equalExact_eq_decide, hit]
    · simp [Term.mapPut, integer_bindings, bind_integer, Term.equalExact_eq_decide, hit, integer_bindings] at ih ⊢
      exact ih

 theorem binding_integer_preserves_mapped_entries (entries : List (Term × Int)) (key : Term) (value : Int) :
    Term.mapPut key (.integer value) (entries.map (fun entry => (entry.1, Term.integer entry.2))) =
      (bind_integer key value entries).map (fun entry => (entry.1, Term.integer entry.2)) := by
  simpa only [integer_bindings] using binding_integer_preserves_encoding entries key value

 theorem merged_cutoff_is_maximum (previous observed : Int) :
    Elixir.Aikido.AI.Proxy.Routing.«merge_cutoff/2» (.integer previous) (.integer observed) =
      .ok (.integer (max previous observed)) := by
  by_cases stronger : previous < observed
  · have ordered : previous ≤ observed := by omega
    simp [Elixir.Aikido.AI.Proxy.Routing.«merge_cutoff/2», Erlang.erlang.«>/2», Ordering.isGT_iff_eq_gt,
      Int.compare_eq_gt, stronger, Int.max_def, ordered]
  · have ordered : observed ≤ previous := by omega
    have maximum : max previous observed = previous := Int.max_eq_left ordered
    simp [Elixir.Aikido.AI.Proxy.Routing.«merge_cutoff/2», Erlang.erlang.«>/2», Ordering.isGT_iff_eq_gt,
      Int.compare_eq_gt, stronger, maximum]

end AikidoProxyProof
