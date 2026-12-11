defmodule Aikido.AI.Proxy.Affinity do
  @moduledoc "Persistable session binding; selection never stores authentication or connection handles."
  use Ash.TypedStruct
  alias Aikido.AI.Proxy.{Config, Provenance, Weighted}

  typed_struct do
    field :key, :string do
      description "Digest binding the session to its configuration revision and route identities, excluding allocation weights."
      allow_nil? false
    end

    field :target_id, :string do
      description "Exact configured target atom name, preserved through JSON checkpoint round trips."
      allow_nil? false
      constraints trim?: false, allow_empty?: true
    end
  end

  @doc "Plan a weighted first assignment or retain the eligible prior binding, followed by ordered safe fallback."
  def plan(%Config{policy: %{routing: :ordered}} = config, _session, _prior, _required),
    do: {:ok, Enum.map(config.targets, & &1.id), nil}

  def plan(%Config{policy: %{session_key: session}} = config, _session, prior, required)
      when is_binary(session),
      do: plan_session(config, session, prior, required)

  def plan(%Config{} = config, session, prior, required)
      when is_binary(session) and byte_size(session) > 0,
      do: plan_session(config, session, prior, required)

  def plan(_, _, _, _), do: {:error, :missing_session_key}

  defp plan_session(config, session, prior, required) do
    key = fingerprint(config, session)
    eligible = Enum.filter(config.targets, &eligible?(&1, required))

    with {:ok, prior} <- cast(prior) do
      selected =
        case retained(eligible, prior, key) do
          :none -> assigned(eligible, key)
          selected -> selected
        end

      ids =
        case selected do
          {:ok, id} -> Weighted.prefer(Enum.map(config.targets, & &1.id), id)
          :none -> []
        end

      {:ok, ids, key}
    end
  end

  @doc "Extract the actual successful target binding from a native proxy response."
  def from_response(%ReqLLM.Response{} = response) do
    case Provenance.get(response) do
      %{affinity_key: key, target_id: target} when is_binary(key) and is_atom(target) ->
        new!(key: key, target_id: Atom.to_string(target))

      _ ->
        nil
    end
  end

  @doc "Adopt successful proxy affinity through the receiving reducer's state return value."
  def adopt(
        %{model: %Config{policy: %{routing: :weighted_sticky}}} = state,
        response
      ),
      do: adopt_binding(state, from_response(response))

  def adopt(state, _response), do: state

  @doc "Adopt a normalized successful binding; non-weighted models and missing bindings retain their state."
  def adopt_binding(
        %{model: %Config{policy: %{routing: :weighted_sticky}}} = state,
        %__MODULE__{} = affinity
      ),
      do: Map.put(state, :proxy_affinity, affinity)

  def adopt_binding(state, _affinity), do: state

  defp cast(nil), do: {:ok, nil}
  defp cast(%__MODULE__{} = affinity), do: cast(Map.from_struct(affinity))

  defp cast(value) when is_map(value) and not is_struct(value) do
    if Enum.all?(Map.keys(value), &(&1 in [:key, :target_id, "key", "target_id"])),
      do: new(value),
      else: {:error, :invalid_affinity}
  end

  defp cast(_), do: {:error, :invalid_affinity}

  defp eligible?(target, required),
    do: target.enabled? && Enum.all?(required, &(&1 in target.capabilities))

  @doc "Retain a binding only when its key matches and its target is in the currently eligible pool."
  def retained(targets, %__MODULE__{key: key, target_id: id}, key) do
    find_retained(targets, id)
  end

  def retained(_, _, _), do: :none

  defp find_retained([], _id), do: :none

  defp find_retained([target | rest], id) do
    if Atom.to_string(target.id) == id,
      do: {:ok, target.id},
      else: find_retained(rest, id)
  end

  defp assigned(targets, key) do
    weights = Enum.map(targets, &{&1.id, &1.weight})
    total = Enum.sum(Enum.map(targets, & &1.weight))

    if total > 0 do
      ticket = key |> Base.decode16!(case: :lower) |> :binary.decode_unsigned() |> rem(total)
      Weighted.choose(weights, ticket)
    else
      :none
    end
  end

  defp fingerprint(config, session) do
    {"aikido.proxy.affinity.v1",
     Config.identity(%{config | targets: Enum.map(config.targets, &%{&1 | weight: 1})}), session}
    |> :erlang.term_to_binary([:deterministic])
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end
end
