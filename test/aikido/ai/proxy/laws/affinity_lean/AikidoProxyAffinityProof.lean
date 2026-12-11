module
public import Elixir.Aikido.AiReact.Checkpoint
@[expose] public section
namespace AikidoProxyAffinityProof
open Lynx
open Elixir.Aikido.AiReact
set_option maxHeartbeats 1000000

theorem checkpoint_preserves_arbitrary_state (entries : List (Term × Term)) :
    ∃ saved, Checkpoint.«externalize/1» (.map entries) = .ok (.map saved) ∧
      Term.mapLookup saved (.atom "proxy_affinity") = Term.mapLookup entries (.atom "proxy_affinity") := by
  simp [Checkpoint.«externalize/1», Erlang.maps.«put/3», Term.mapLookup_mapPut]
end AikidoProxyAffinityProof
