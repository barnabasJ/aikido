module

public import AikidoProxyProof.Targets

@[expose] public section

set_option maxHeartbeats 4000000
set_option maxRecDepth 8192

namespace AikidoProxyProof
open Lynx

 def encoded_cooldowns (entries : List (Term × Int)) : Term :=
  .map (entries.map (fun entry => (entry.1, Term.integer entry.2)))

 theorem map_get_returns_lookup (entries : List (Term × Term)) (key default : Term) :
    Elixir.Map.«get/3» (.map entries) key default = .ok ((Term.mapLookup entries key).getD default) := by
  simp only [Elixir.Map.«get/3», Term.getMapKeys_single]
  cases found : Term.mapLookup entries key <;> simp

 theorem cooldown_lookup_returns_integer (entries : List (Term × Int)) (key : Term) :
    ∃ value : Int, Elixir.Map.«get/3» (encoded_cooldowns entries) key (.integer (-1)) = .ok (.integer value) := by
  induction entries with
  | nil => exact ⟨-1, rfl⟩
  | cons first tail ih =>
    by_cases hit : Term.compareExact (Term.fuel key first.1) key first.1 = .eq
    · refine ⟨first.2, ?_⟩
      simp [encoded_cooldowns, map_get_returns_lookup, Term.mapLookup, Term.equalExact_eq_decide, hit]
    · obtain ⟨value, found⟩ := ih
      refine ⟨value, ?_⟩
      simpa [encoded_cooldowns, map_get_returns_lookup, Term.mapLookup, Term.equalExact_eq_decide, hit] using found

 structure CandidateFields where
  id : String
  enabled : Bool
  compatible : Bool
  cutoff : Int

 def CandidateFields.encoded (candidate : CandidateFields) : Term :=
  .tuple #[.atom candidate.id, boolean_term candidate.enabled, boolean_term candidate.compatible, .integer candidate.cutoff]

 def encoded_candidates (candidates : List CandidateFields) : Term :=
  Term.list (candidates.map CandidateFields.encoded)

 theorem candidates_are_defined_and_configured (ids : List String) (targets : List TargetFields)
    (required : List Term) (cooldowns : List (Term × Int)) :
    ∃ candidates : List CandidateFields,
      Elixir.Aikido.AI.Proxy.Routing.«build_candidates/4» (Term.list (ids.map Term.atom)) (encoded_targets targets)
        (Term.list required) (encoded_cooldowns cooldowns) = .ok (encoded_candidates candidates) ∧
      (∀ candidate ∈ candidates, ∃ target ∈ targets, target.id = candidate.id) ∧
      (candidates.map CandidateFields.id).Sublist ids := by
  induction ids with
  | nil => exact ⟨[], rfl, by simp, List.Sublist.slnil⟩
  | cons id tail ih =>
    obtain ⟨rest, built, members, ordered⟩ := ih
    obtain ⟨answer, found, configured⟩ := find_target_returns_configured_member targets id
    cases answer with
    | none =>
      refine ⟨rest, ?_, members, ordered.cons id⟩
      simp [Elixir.Aikido.AI.Proxy.Routing.«build_candidates/4», built, found]
    | some target =>
      let compatible := required.all (fun item => target.capabilities.any (fun value =>
        decide (Term.compareExact (Term.fuel item value) item value = .eq)))
      have supported := supports_exactly_required_capabilities required target.capabilities
      obtain ⟨cutoff, observed⟩ := cooldown_lookup_returns_integer cooldowns target.capacity_key
      have grouped := capacity_keys_follow_declared_groups target
      simp only [TargetFields.encoded] at grouped
      let candidate : CandidateFields := ⟨id, target.enabled, compatible, cutoff⟩
      refine ⟨candidate :: rest, ?_, ?_, ?_⟩
      · simp [Elixir.Aikido.AI.Proxy.Routing.«build_candidates/4», built, found,
          TargetFields.encoded, Term.getMapKeys, lookup_projection, supported, grouped, observed,
          encoded_candidates, CandidateFields.encoded, candidate, compatible]
      · intro item contained
        cases contained with
        | head =>
          obtain ⟨member, named⟩ := configured target rfl
          exact ⟨target, member, named⟩
        | tail _ member => exact members item member
      · simpa [candidate] using ordered.cons_cons id

end AikidoProxyProof
