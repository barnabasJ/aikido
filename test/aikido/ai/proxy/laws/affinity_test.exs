defmodule Aikido.AI.Proxy.AffinityLawsTest do
  use ExUnit.Case, async: true
  use Lynx.Case
  alias Aikido.AI.Proxy.{Affinity, Config, CredentialReference, Policy, Target}
  alias Aikido.AiReact.{Checkpoint, Slice}

  def weighted_model do
    %Config{
      targets: [
        %Target{
          id: :a,
          model: "openai:synthetic",
          credentials: %CredentialReference{
            resolver: Aikido.AI.Proxy.CredentialResolver,
            reference: %{id: "synthetic"}
          }
        },
        %Target{
          id: :b,
          model: "openai:synthetic",
          weight: 0,
          credentials: %CredentialReference{
            resolver: Aikido.AI.Proxy.CredentialResolver,
            reference: %{id: "standby"}
          }
        }
      ],
      policy: %Policy{routing: :weighted_sticky}
    }
  end

  def restored_affinity(prior, key, context, tokens) do
    %{model: weighted_model(), proxy_affinity: prior}
    |> Affinity.adopt_binding(%Affinity{key: key, target_id: "b"})
    |> Checkpoint.externalize()
    |> Checkpoint.reinstate(context, tokens)
    |> Map.fetch!(:proxy_affinity)
  end

  laws "production affinity retention" do
    law eligible_binding_is_retained(id, key),
      requires: is_atom(id) and is_binary(key),
      ensures:
        Affinity.retained([%{id: id}], %Affinity{key: key, target_id: Atom.to_string(id)}, key) ===
          {:ok, id},
      proof: ~LEAN"""
      simp only [«eligible_binding_is_retained:requires/2»] at requires
      cases id <;> simp at requires
      rename_i idName
      simp [«eligible_binding_is_retained:ensures/2», Elixir.Aikido.AI.Proxy.Affinity.«retained/3»,
        Elixir.Aikido.AI.Proxy.Affinity.«find_retained/2», Lynx.Term.getMapKeys,
        Erlang.erlang.«atom_to_binary/1», Erlang.erlang.«atom_to_binary/2»,
        Erlang.erlang.«=:=/2», Erlang.erlang.«==/2»]
      """
  end

  laws "production affinity pools" do
    postlude("retention_lean")

    law a_missing_binding_cannot_select_a_target(targets, key),
      ensures: Affinity.retained(targets, nil, key) === :none,
      proof: ~LEAN"""
      simp [«a_missing_binding_cannot_select_a_target:ensures/2»,
        Elixir.Aikido.AI.Proxy.Affinity.«retained/3», Lynx.Term.getMapKeys, Erlang.erlang.«=:=/2»]
      """
  end

  laws "production affinity invalidation" do
    law a_changed_key_cannot_retain_an_old_binding(targets, prior_key, current_key, id),
      requires: is_binary(prior_key) and is_binary(current_key) and current_key !== prior_key,
      ensures:
        Affinity.retained(targets, %Affinity{key: prior_key, target_id: id}, current_key) ===
          :none,
      proof: ~LEAN"""
      simp only [«a_changed_key_cannot_retain_an_old_binding:requires/4»] at requires
      simp_all [«a_changed_key_cannot_retain_an_old_binding:ensures/4»,
        Elixir.Aikido.AI.Proxy.Affinity.«retained/3», Lynx.Term.getMapKeys,
        Erlang.erlang.«=:=/2», Erlang.erlang.«=/=/2»]
      """

    law an_empty_eligible_pool_cannot_retain_a_binding(key, id),
      ensures: Affinity.retained([], %Affinity{key: key, target_id: id}, key) === :none,
      proof: ~LEAN"""
      simp [«an_empty_eligible_pool_cannot_retain_a_binding:ensures/2»,
        Elixir.Aikido.AI.Proxy.Affinity.«retained/3», Elixir.Aikido.AI.Proxy.Affinity.«find_retained/2»,
        Lynx.Term.getMapKeys, Erlang.erlang.«=:=/2»]
      """
  end

  laws "production checkpoint preservation" do
    postlude("affinity_lean")

    law checkpoint_preserves_affinity(binding),
      ensures:
        Map.get(Slice.externalize(%{proxy_affinity: binding}), :proxy_affinity) === binding,
      proof: ~LEAN"""
      simp [«checkpoint_preserves_affinity:ensures/1», Elixir.Aikido.AiReact.Slice.«externalize/1», Elixir.Aikido.AiReact.Checkpoint.«externalize/1»,
        Elixir.Map.«get/2», Elixir.Map.«get/3», Erlang.maps.«put/3»,
        Lynx.Term.getMapKeys_single, Lynx.Term.mapLookup_mapPut,
        Erlang.erlang.«=:=/2»]
      simp [Lynx.Term.mapLookup]
      """
  end

  laws "production fallback adoption" do
    law successful_fallback_replaces_the_prior_binding(prior, key, target),
      requires: is_binary(key) and is_binary(target),
      ensures:
        Map.get(
          Affinity.adopt_binding(
            %{model: weighted_model(), proxy_affinity: prior},
            %Affinity{key: key, target_id: target}
          ),
          :proxy_affinity
        ) === %Affinity{key: key, target_id: target},
      proof: ~LEAN"""
      simp [«successful_fallback_replaces_the_prior_binding:ensures/3»,
        «weighted_model/0», lynx_literal_nlfbz5rx, Elixir.Aikido.AI.Proxy.Affinity.«adopt_binding/2», Lynx.Term.getMapKeys,
        Elixir.Map.«get/2», Elixir.Map.«get/3», Erlang.maps.«put/3»,
        Lynx.Term.mapPut, Erlang.erlang.«=:=/2»]
      """
  end

  laws "production restore preservation" do
    postlude(["affinity_lean", "restore_lean"])

    law restore_preserves_affinity(binding, context, tokens),
      requires: is_integer(tokens) and tokens >= 0,
      ensures:
        Map.get(
          Checkpoint.reinstate(%{proxy_affinity: binding}, context, tokens),
          :proxy_affinity
        ) === binding,
      proof: ~LEAN"""
      obtain ⟨restored, run, preserved⟩ := AikidoProxyRestoreProof.restore_preserves_arbitrary_state
        [(Lynx.Term.atom "proxy_affinity", binding)] context tokens
      simp [«restore_preserves_affinity:ensures/3», run]
      simp only [Elixir.Map.«get/2», Elixir.Map.«get/3», Lynx.Term.getMapKeys_single, preserved]
      simp [Lynx.Term.mapLookup, Erlang.erlang.«=:=/2»]
      """

    law fresh_restore_preserves_affinity(binding, context, tokens),
      requires: is_integer(tokens) and tokens >= 0,
      ensures:
        Map.get(
          Checkpoint.reinstate_fresh(%{proxy_affinity: binding}, context, tokens),
          :proxy_affinity
        ) === binding,
      proof: ~LEAN"""
      obtain ⟨restored, run, preserved⟩ := AikidoProxyRestoreProof.fresh_restore_preserves_arbitrary_state
        [(Lynx.Term.atom "proxy_affinity", binding)] context tokens
      simp [«fresh_restore_preserves_affinity:ensures/3», run]
      simp only [Elixir.Map.«get/2», Elixir.Map.«get/3», Lynx.Term.getMapKeys_single, preserved]
      simp [Lynx.Term.mapLookup, Erlang.erlang.«=:=/2»]
      """
  end

  laws "production fallback binding maps" do
    postlude("adoption_lean")

    law a_missing_successful_binding_preserves_state(prior),
      ensures:
        Affinity.adopt_binding(%{model: weighted_model(), proxy_affinity: prior}, nil) === %{
          model: weighted_model(),
          proxy_affinity: prior
        },
      proof: ~LEAN"""
      simp [«a_missing_successful_binding_preserves_state:ensures/1», «weighted_model/0»,
        lynx_literal_nlfbz5rx, Elixir.Aikido.AI.Proxy.Affinity.«adopt_binding/2»,
        Lynx.Term.getMapKeys, Erlang.erlang.«=:=/2»]
      """
  end

  laws "production restored binding witness" do
    law interrupted_restore_keeps_the_successful_target(binding),
      ensures:
        Map.get(Checkpoint.reinstate(%{proxy_affinity: binding}, nil, 0), :proxy_affinity) ===
          binding,
      proof: ~LEAN"""
      simp [«interrupted_restore_keeps_the_successful_target:ensures/1»,
        Elixir.Aikido.AiReact.Checkpoint.«reinstate/3», Elixir.Aikido.AiReact.Checkpoint.«externalize/1»,
        Elixir.Aikido.AiReact.Conversation.«replace_context/3»,
        Elixir.Map.«get/2», Elixir.Map.«get/3», Erlang.maps.«put/3», Lynx.Term.getMapKeys_single]
      simp [Lynx.Term.getMapKeys, Lynx.Term.mapPut, Lynx.Term.mapLookup, Erlang.erlang.«=:=/2»]
      """
  end

  laws "production sticky fallback round trip" do
    law a_successful_fallback_is_retained_after_restore(prior, key, context, tokens),
      requires: is_binary(key) and is_integer(tokens) and tokens >= 0,
      ensures:
        Affinity.retained(
          weighted_model().targets,
          restored_affinity(prior, key, context, tokens),
          key
        ) === {:ok, :b},
      proof: ~LEAN"""
      let a : Lynx.Term := .bitstring ⟨#[97]⟩ 0 (Lynx.Term.Bitstring.valid_aligned _)
      let b : Lynx.Term := .bitstring ⟨#[98]⟩ 0 (Lynx.Term.Bitstring.valid_aligned _)
      have different : Lynx.Term.compare (Lynx.Term.fuel a b) a b = .lt := by decide
      have same : Lynx.Term.compare (Lynx.Term.fuel b b) b b = .eq := Lynx.Term.compare_self b
      simp only [a, b] at different same
      simp [«a_successful_fallback_is_retained_after_restore:ensures/4», «restored_affinity/4»,
        «weighted_model/0», lynx_literal_nlfbz5rx,
        Elixir.Aikido.AI.Proxy.Affinity.«adopt_binding/2», Elixir.Aikido.AI.Proxy.Affinity.«retained/3»,
        Elixir.Aikido.AI.Proxy.Affinity.«find_retained/2»,
        Elixir.Aikido.AiReact.Checkpoint.«externalize/1», Elixir.Aikido.AiReact.Checkpoint.«reinstate/3»,
        Elixir.Aikido.AiReact.Conversation.«replace_context/3»,
        Elixir.Map.«get/2», Elixir.Map.«get/3», Erlang.erlang.«map_get/2»,
        Erlang.maps.«put/3», Lynx.Term.getMapKeys, Lynx.Term.mapPut,
        Erlang.erlang.«atom_to_binary/1», Erlang.erlang.«atom_to_binary/2»,
        Erlang.erlang.«=:=/2», Erlang.erlang.«==/2»]
      have a_bytes : "a".toByteArray = ⟨#[97]⟩ := by decide
      have b_bytes : "b".toByteArray = ⟨#[98]⟩ := by decide
      simp [a_bytes, b_bytes, different, same]
      """
  end

  test "sticky law assumptions include a real fallback, populated history and interrupted work" do
    assert {:ok, config} = Config.new(weighted_model())
    prior = Affinity.new!(key: "revision-session", target_id: "a")
    fallback = Affinity.new!(key: "revision-session", target_id: "b")
    context = ReqLLM.Context.new([ReqLLM.Context.user("synthetic history")])

    state = %{
      model: config,
      proxy_affinity: prior,
      context: context,
      status: :running,
      application_data: %{id: 42}
    }

    accepted = Affinity.adopt_binding(state, fallback)
    restored = accepted |> Slice.externalize() |> Slice.reinstate()
    assert restored.proxy_affinity == fallback
    assert restored.application_data == state.application_data
    assert restored.status == :failed
    assert restored.error == :interrupted

    assert Affinity.retained(config.targets, restored.proxy_affinity, "revision-session") ==
             {:ok, :b}

    assert Slice.reinstate(accepted, %{fresh?: true}).proxy_affinity == fallback
    assert Affinity.retained(config.targets, fallback, "changed-revision") == :none
  end
end
