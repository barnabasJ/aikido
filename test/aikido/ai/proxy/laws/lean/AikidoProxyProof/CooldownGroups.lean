module

public import AikidoProxyProof.Candidates

@[expose] public section

namespace AikidoProxyProof
open Lynx

 theorem observed_block_excludes_capacity_group (source target : TargetFields)
    (cooldowns : List (Term × Term)) (previous observed now : Int) (compatible : Bool)
    (shared : source.capacity_key = target.capacity_key) (blocked : now < observed) :
    (do
      let key ← Elixir.Aikido.AI.Proxy.Routing.«group/1» source.encoded
      let cutoff ← Elixir.Aikido.AI.Proxy.Routing.«merge_cutoff/2» (.integer previous) (.integer observed)
      let updated ← Erlang.maps.«put/3» key cutoff (.map cooldowns)
      let target_key ← Elixir.Aikido.AI.Proxy.Routing.«group/1» target.encoded
      let target_cutoff ← Elixir.Map.«get/3» updated target_key (.integer (-1))
      Elixir.Aikido.AI.Proxy.Routing.«eligible?/4» (boolean_term target.enabled)
        (boolean_term compatible) target_cutoff (.integer now)) = .ok (.atom "false") := by
  have source_group := capacity_keys_follow_declared_groups source
  have target_group := capacity_keys_follow_declared_groups target
  by_cases stronger : previous < observed
  all_goals
    cases enabled : target.enabled <;> cases compatible <;>
      simp [source_group, target_group, shared, Elixir.Aikido.AI.Proxy.Routing.«merge_cutoff/2»,
        Erlang.erlang.«>/2», Ordering.isGT_iff_eq_gt, Int.compare_eq_gt, stronger,
        Erlang.maps.«put/3», map_get_returns_lookup, Term.compareExact_self,
        Elixir.Aikido.AI.Proxy.Routing.«eligible?/4», boolean_term, Erlang.erlang.«=</2»,
        Ordering.isLE_iff_ne_gt, Int.compare_eq_gt] <;> omega

end AikidoProxyProof
