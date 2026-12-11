module
public import Elixir.Aikido.AI.Proxy.Affinity
@[expose] public section
namespace AikidoProxyRetentionProof
open Lynx
open Elixir.Aikido.AI.Proxy
set_option maxHeartbeats 1000000

def encoded_targets (names : List String) (fields : String → List (Term × Term)) : Term :=
  Term.list (names.map fun name => .map (Term.mapPut (.atom "id") (.atom name) (fields name)))

def serialized_id (name : String) : Term :=
  .bitstring name.toUTF8 0 (Term.Bitstring.valid_aligned _)

def matching (name : String) (stored : Term) : Bool :=
  decide (Term.compare (Term.fuel (serialized_id name) stored) (serialized_id name) stored = .eq)

def retained_result : Option String → Term
  | none => .atom "none"
  | some name => .tuple #[.atom "ok", .atom name]

def encoded_binding (key stored : Term) : Term :=
  .map [(.atom "__struct__", .atom "Elixir.Aikido.AI.Proxy.Affinity"),
    (.atom "key", key), (.atom "target_id", stored)]

/-- A matching key reaches the actual search for every pool and stored identity. -/
theorem matching_key_uses_production_search (names : List String)
    (fields : String → List (Term × Term)) (key stored : Term) :
    Affinity.«retained/3» (encoded_targets names fields) (encoded_binding key stored) key =
      Affinity.«find_retained/2» (encoded_targets names fields) stored := by
  simp [Affinity.«retained/3», encoded_binding, Term.getMapKeys, Erlang.erlang.«=:=/2»]

/-- The actual production search returns the first matching configured identity
for every finite eligible pool, or a defined none when the identity is absent.
All unrelated target fields, including native struct tags and weights, are arbitrary. -/
theorem search_is_first_matching_identity (names : List String)
    (fields : String → List (Term × Term)) (stored : Term) :
    Affinity.«find_retained/2» (encoded_targets names fields) stored =
      .ok (retained_result (names.find? fun name => matching name stored)) := by
  induction names with
  | nil => simp [encoded_targets, retained_result, Affinity.«find_retained/2»]
  | cons name rest ih =>
    by_cases found : Term.compare (Term.fuel (serialized_id name) stored) (serialized_id name) stored = .eq
    all_goals simp only [serialized_id, String.toUTF8_eq_toByteArray] at found
    all_goals simp only [encoded_targets] at ih
    all_goals simp [encoded_targets, retained_result, Affinity.«find_retained/2»,
      Term.getMapKeys_single, Term.mapLookup_mapPut,
      Erlang.erlang.«atom_to_binary/1», Erlang.erlang.«atom_to_binary/2», Erlang.erlang.«==/2»,
      serialized_id, matching, found, ih, List.find?]

/-- A retained winner belongs to the eligible configured pool, with a defined result. -/
theorem retained_winner_is_configured (names : List String)
    (fields : String → List (Term × Term)) (key stored : Term) :
    ∃ result, Affinity.«retained/3» (encoded_targets names fields) (encoded_binding key stored) key = .ok result ∧
      (result = .atom "none" ∨ ∃ name ∈ names, result = .tuple #[.atom "ok", .atom name]) := by
  rw [matching_key_uses_production_search, search_is_first_matching_identity]
  cases selected : names.find? (fun name => matching name stored) with
  | none => exact ⟨_, rfl, Or.inl rfl⟩
  | some name =>
    exact ⟨_, rfl, Or.inr ⟨name, List.mem_of_find?_eq_some selected, rfl⟩⟩
end AikidoProxyRetentionProof
