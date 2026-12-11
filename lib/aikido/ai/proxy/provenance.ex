defmodule Aikido.AI.Proxy.Provenance do
  @moduledoc """
  Secret-free authorship metadata for one successful model interaction.

  Buffered responses carry this record in both `provider_meta.aikido_proxy` and
  the generated message's `metadata.aikido_proxy`. Native stream materialization
  retains it in `provider_meta`; use `message/1` when persisting that response's
  message. Aikido agents do this automatically for accepted model messages.

  The selected model identifies the requested provider route. `resolved_model`
  identifies the successful stream source's canonical native model. `response_model`
  records a provider-reported model when available; an upstream provider may
  itself route an alias, so this is not evidence of its internal implementation.
  """
  use Ash.TypedStruct

  typed_struct do
    field :affinity_key, :string do
      description "Opaque session/configuration binding for retaining the actual successful target."
    end

    field :version, :integer do
      description "Version of this persistence metadata contract."
      default 1
      allow_nil? false
    end

    field :proxy_name, :string do
      description "Application supplied logical model alias, when configured."
    end

    field :proxy_revision, :string do
      description "Pinned proxy configuration revision."
      allow_nil? false
    end

    field :target_id, :atom do
      description "Configured target that produced the output."
      allow_nil? false
    end

    field :provider, :string do
      description "Provider selected for this native target call."
      allow_nil? false
    end

    field :selected_model, :string do
      description "Model identifier requested from the selected provider."
      allow_nil? false
    end

    field :response_model, :string do
      description "Provider-reported model identifier when retained by the native response."
    end

    field :resolved_model, :string do
      description "Canonical native SDK model identifier when available from the selected stream source."
    end

    field :request_id, :string do
      description "Logical proxy request joining its attempt records."
      allow_nil? false
    end

    field :attempt, :integer do
      description "Reservation that produced the output, including any earlier failed attempts."
      allow_nil? false
    end

    field :initial_target_id, :atom do
      description "First selected target for this logical request, when observed."
    end

    field :retried?, :boolean do
      description "Whether output followed an earlier reserved native call."
      default false
      allow_nil? false
    end

    field :fallback?, :boolean do
      description "Whether this output came from a different target than the first selection."
      allow_nil? false
    end
  end

  @doc "Construct a serializable authorship record from the selected attempt; never includes credential references."
  def from_attempt(descriptor, response_model \\ nil, native_model \\ nil) do
    target = Enum.find(descriptor.config.targets, &(&1.id == descriptor.target_id))
    [provider, model] = String.split(target.model, ":", parts: 2)

    new!(%{
      affinity_key: affinity_key(descriptor),
      proxy_name: descriptor.config.name,
      proxy_revision: descriptor.config.id,
      target_id: target.id,
      provider: provider,
      selected_model: model,
      response_model: response_model,
      resolved_model: resolved_model(native_model),
      request_id: descriptor.request_id,
      attempt: descriptor.attempt,
      initial_target_id: Map.get(descriptor, :initial_target_id),
      retried?: descriptor.attempt > 1,
      fallback?: fallback?(descriptor)
    })
    |> Map.from_struct()
  end

  defp affinity_key(%{config: %{policy: %{routing: :weighted_sticky}}, correlation: correlation}),
    do: Map.get(correlation, :affinity_key)

  defp affinity_key(_), do: nil

  defp resolved_model(%LLMDB.Model{id: id}), do: id
  defp resolved_model(nil), do: nil

  defp fallback?(%{initial_target_id: first} = descriptor) when not is_nil(first),
    do: descriptor.target_id != first

  defp fallback?(descriptor), do: descriptor.attempt > 1

  @doc "Read the proxy authorship record from a native response."
  def get(%ReqLLM.Response{provider_meta: metadata}),
    do: metadata[:aikido_proxy] || metadata["aikido_proxy"]

  @doc "Return the generated message with proxy authorship retained for transcript persistence."
  def message(%ReqLLM.Response{message: %ReqLLM.Message{} = message} = response) do
    case get(response) do
      nil -> message
      record -> %{message | metadata: Map.put(message.metadata, :aikido_proxy, record)}
    end
  end

  def message(%ReqLLM.Response{message: message}), do: message

  @doc "Attach authorship to the generated message and its matching final context entry."
  def attach(%ReqLLM.Response{} = response) do
    annotated = message(response)

    %{
      response
      | message: annotated,
        context: annotate_context(response.context, response.message, annotated)
    }
  end

  defp annotate_context(%ReqLLM.Context{messages: messages} = context, original, annotated) do
    index =
      messages
      |> Enum.with_index()
      |> Enum.reduce(nil, fn {message, index}, found ->
        if message === original, do: index, else: found
      end)

    if is_nil(index),
      do: context,
      else: %{context | messages: List.replace_at(messages, index, annotated)}
  end

  defp annotate_context(context, _, _), do: context
end
