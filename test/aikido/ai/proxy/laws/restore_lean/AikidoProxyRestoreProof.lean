module
public import Elixir.Aikido.AiReact.Checkpoint
public import AikidoProxyAffinityProof
@[expose] public section
namespace AikidoProxyRestoreProof
open Lynx
open Elixir.Aikido.AiReact
set_option maxHeartbeats 1000000

theorem restore_preserves_arbitrary_state (entries : List (Term × Term)) (context tokens : Term) :
    ∃ restored, Checkpoint.«reinstate/3» (.map entries) context tokens = .ok (.map restored) ∧
      Term.mapLookup restored (.atom "proxy_affinity") = Term.mapLookup entries (.atom "proxy_affinity") := by
  cases found : Term.mapLookup entries (.atom "status") with
  | none =>
    simp [Checkpoint.«reinstate/3», Checkpoint.«externalize/1», Conversation.«replace_context/3»,
      Erlang.maps.«put/3», Elixir.Map.«get/2», Elixir.Map.«get/3», Term.getMapKeys_single,
      Term.mapLookup_mapPut, found]
  | some status =>
    by_cases setup : status = .atom "setup"
    · subst status
      simp [Checkpoint.«reinstate/3», Checkpoint.«externalize/1», Conversation.«replace_context/3»,
        Erlang.maps.«put/3», Elixir.Map.«get/2», Elixir.Map.«get/3», Term.getMapKeys_single,
        Term.mapLookup_mapPut, found]
    · by_cases running : status = .atom "running"
      · subst status
        simp [Checkpoint.«reinstate/3», Checkpoint.«externalize/1», Conversation.«replace_context/3»,
          Erlang.maps.«put/3», Elixir.Map.«get/2», Elixir.Map.«get/3», Term.getMapKeys_single,
          Term.mapLookup_mapPut, found]
      · by_cases waiting : status = .atom "waiting"
        · subst status
          simp [Checkpoint.«reinstate/3», Checkpoint.«externalize/1», Conversation.«replace_context/3»,
            Erlang.maps.«put/3», Elixir.Map.«get/2», Elixir.Map.«get/3», Term.getMapKeys_single,
            Term.mapLookup_mapPut, found]
        · simp [Checkpoint.«reinstate/3», Checkpoint.«externalize/1», Conversation.«replace_context/3»,
            Erlang.maps.«put/3», Elixir.Map.«get/2», Elixir.Map.«get/3», Term.getMapKeys_single,
            Term.mapLookup_mapPut, found, setup, running, waiting]
theorem fresh_restore_preserves_arbitrary_state (entries : List (Term × Term)) (context tokens : Term) :
    ∃ restored, Checkpoint.«reinstate_fresh/3» (.map entries) context tokens = .ok (.map restored) ∧
      Term.mapLookup restored (.atom "proxy_affinity") = Term.mapLookup entries (.atom "proxy_affinity") := by
  simp [Checkpoint.«reinstate_fresh/3», Checkpoint.«externalize/1», Conversation.«replace_context/3»,
    Erlang.maps.«put/3», Term.mapLookup_mapPut]

/-- A real projection followed by a real restore preserves any prior binding. -/
theorem checkpoint_restore_round_trip (entries : List (Term × Term)) (context tokens : Term) :
    ∃ saved restored,
      Checkpoint.«externalize/1» (.map entries) = .ok (.map saved) ∧
      Checkpoint.«reinstate/3» (.map saved) context tokens = .ok (.map restored) ∧
      Term.mapLookup restored (.atom "proxy_affinity") = Term.mapLookup entries (.atom "proxy_affinity") := by
  obtain ⟨saved, saving, saved_binding⟩ := AikidoProxyAffinityProof.checkpoint_preserves_arbitrary_state entries
  obtain ⟨restored, restoring, restored_binding⟩ := restore_preserves_arbitrary_state saved context tokens
  exact ⟨saved, restored, saving, restoring, restored_binding.trans saved_binding⟩

end AikidoProxyRestoreProof
