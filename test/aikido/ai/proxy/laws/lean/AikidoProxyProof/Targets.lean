module

public import AikidoProxyProof.Accounting

@[expose] public section

set_option maxHeartbeats 4000000
set_option maxRecDepth 8192

namespace AikidoProxyProof
open Lynx

 structure TargetFields where
  id : String
  enabled : Bool
  capabilities : List Term
  capacity : Term
  fields : List (Term × Term)

 def boolean_term : Bool → Term
  | true => .atom "true"
  | false => .atom "false"

 def TargetFields.encoded (target : TargetFields) : Term := .map <|
  Term.mapPut (.atom "id") (.atom target.id) <|
  Term.mapPut (.atom "enabled?") (boolean_term target.enabled) <|
  Term.mapPut (.atom "capabilities") (Term.list target.capabilities) <|
  Term.mapPut (.atom "capacity_group") target.capacity target.fields

 def encoded_targets (targets : List TargetFields) : Term := Term.list (targets.map TargetFields.encoded)

 theorem target_ids_are_configured_ids (targets : List TargetFields) :
    Elixir.Aikido.AI.Proxy.Routing.«target_ids/1» (encoded_targets targets) =
      .ok (Term.list (targets.map (fun target => Term.atom target.id))) := by
  induction targets with
  | nil => rfl
  | cons first tail ih =>
    simp [encoded_targets, TargetFields.encoded, Elixir.Aikido.AI.Proxy.Routing.«target_ids/1»,
      Term.getMapKeys, lookup_projection, ih, encoded_targets] at *

 theorem find_target_is_first_configured_match (targets : List TargetFields) (id : String) :
    Elixir.Aikido.AI.Proxy.Routing.«find_target/2» (encoded_targets targets) (.atom id) =
      .ok (match targets.find? (fun target => decide (target.id = id)) with
        | none => .atom "nil"
        | some target => target.encoded) := by
  induction targets with
  | nil => rfl
  | cons first tail ih =>
    by_cases hit : first.id = id
    · simp [encoded_targets, TargetFields.encoded, Elixir.Aikido.AI.Proxy.Routing.«find_target/2»,
        Term.getMapKeys, lookup_projection, Erlang.erlang.«=:=/2», hit]
    · simpa [encoded_targets, TargetFields.encoded, Elixir.Aikido.AI.Proxy.Routing.«find_target/2»,
        Term.getMapKeys, lookup_projection, Erlang.erlang.«=:=/2», hit, Ne.symm hit, List.find?_cons] using ih

 theorem find_target_returns_configured_member (targets : List TargetFields) (id : String) :
    ∃ answer : Option TargetFields,
      Elixir.Aikido.AI.Proxy.Routing.«find_target/2» (encoded_targets targets) (.atom id) =
        .ok (match answer with | none => .atom "nil" | some target => target.encoded) ∧
      (∀ target, answer = some target → target ∈ targets ∧ target.id = id) := by
  induction targets with
  | nil => exact ⟨none, rfl, by simp⟩
  | cons first tail ih =>
    by_cases hit : first.id = id
    · refine ⟨some first, ?_, ?_⟩
      · simp [encoded_targets, TargetFields.encoded, Elixir.Aikido.AI.Proxy.Routing.«find_target/2»,
          Term.getMapKeys, lookup_projection, Erlang.erlang.«=:=/2», hit]
      · intro target chosen
        cases chosen
        exact ⟨List.mem_cons_self, hit⟩
    · obtain ⟨answer, found, member⟩ := ih
      refine ⟨answer, ?_, ?_⟩
      · simp [encoded_targets, TargetFields.encoded, Elixir.Aikido.AI.Proxy.Routing.«find_target/2»,
          Term.getMapKeys, lookup_projection, Erlang.erlang.«=:=/2», hit, Ne.symm hit,
          found, encoded_targets] at *
      · intro target chosen
        obtain ⟨contained, named⟩ := member target chosen
        exact ⟨List.mem_cons_of_mem first contained, named⟩

 theorem configured_id_is_found (targets : List TargetFields) (id : String)
    (present : ∃ target ∈ targets, target.id = id) :
    ∃ selected ∈ targets, selected.id = id ∧
      Elixir.Aikido.AI.Proxy.Routing.«find_target/2» (encoded_targets targets) (.atom id) = .ok selected.encoded := by
  cases found : targets.find? (fun target => decide (target.id = id)) with
  | none =>
    have absent := List.find?_eq_none.mp found
    obtain ⟨target, member, named⟩ := present
    have contradiction := absent target member
    simp [named] at contradiction
  | some selected =>
    refine ⟨selected, List.mem_of_find?_eq_some found, ?_, ?_⟩
    · simpa using List.find?_some found
    · simpa [found] using find_target_is_first_configured_match targets id

 def TargetFields.capacity_key (target : TargetFields) : Term :=
  match target.capacity with
  | .atom "nil" => .tuple #[.atom "target", .atom target.id]
  | value => .tuple #[.atom "group", value]

 theorem capacity_keys_follow_declared_groups (target : TargetFields) :
    Elixir.Aikido.AI.Proxy.Routing.«group/1» target.encoded = .ok target.capacity_key := by
  cases target with
  | mk id enabled capabilities capacity fields =>
    cases capacity <;>
      simp [Elixir.Aikido.AI.Proxy.Routing.«group/1», TargetFields.encoded,
        TargetFields.capacity_key, Term.getMapKeys, lookup_projection]
    rename_i group
    by_cases absent : group = "nil" <;>
      simp [absent]

 theorem contains_returns_a_boolean (values : List Term) (item : Term) :
    ∃ answer : Bool,
      Elixir.Aikido.AI.Proxy.Routing.«contains?/2» (Term.list values) item = .ok (boolean_term answer) := by
  induction values with
  | nil => exact ⟨false, rfl⟩
  | cons first tail ih =>
    by_cases hit : Term.compareExact (Term.fuel item first) item first = .eq
    · exact ⟨true, by simp [Elixir.Aikido.AI.Proxy.Routing.«contains?/2», Erlang.erlang.«=:=/2», boolean_term, hit]⟩
    · obtain ⟨answer, found⟩ := ih
      exact ⟨answer, by simp [Elixir.Aikido.AI.Proxy.Routing.«contains?/2», Erlang.erlang.«=:=/2», hit, found]⟩

 theorem supports_returns_a_boolean (required evidence : List Term) :
    ∃ answer : Bool,
      Elixir.Aikido.AI.Proxy.Routing.«supports?/2» (Term.list required) (Term.list evidence) = .ok (boolean_term answer) := by
  induction required with
  | nil => exact ⟨true, rfl⟩
  | cons first tail ih =>
    obtain ⟨present, membership⟩ := contains_returns_a_boolean evidence first
    obtain ⟨answer, supported⟩ := ih
    cases present with
    | false => exact ⟨false, by simp [Elixir.Aikido.AI.Proxy.Routing.«supports?/2», membership, boolean_term]⟩
    | true => exact ⟨answer, by simp [Elixir.Aikido.AI.Proxy.Routing.«supports?/2», membership, boolean_term, supported]⟩

 theorem contains_is_exact_membership (values : List Term) (item : Term) :
    Elixir.Aikido.AI.Proxy.Routing.«contains?/2» (Term.list values) item =
      .ok (boolean_term (values.any (fun value => decide (Term.compareExact (Term.fuel item value) item value = .eq)))) := by
  induction values with
  | nil => rfl
  | cons first tail ih =>
    by_cases hit : Term.compareExact (Term.fuel item first) item first = .eq <;>
      simp [Elixir.Aikido.AI.Proxy.Routing.«contains?/2», Erlang.erlang.«=:=/2», boolean_term, hit, ih]

 theorem supports_exactly_required_capabilities (required evidence : List Term) :
    Elixir.Aikido.AI.Proxy.Routing.«supports?/2» (Term.list required) (Term.list evidence) =
      .ok (boolean_term (required.all (fun item => evidence.any (fun value =>
        decide (Term.compareExact (Term.fuel item value) item value = .eq))))) := by
  induction required with
  | nil => rfl
  | cons first tail ih =>
    cases present : evidence.any (fun value => decide (Term.compareExact (Term.fuel first value) first value = .eq)) <;>
      simp [Elixir.Aikido.AI.Proxy.Routing.«supports?/2», contains_is_exact_membership,
        boolean_term, present, ih]

end AikidoProxyProof
