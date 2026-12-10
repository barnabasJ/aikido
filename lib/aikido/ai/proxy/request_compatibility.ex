defmodule Aikido.AI.Proxy.RequestCompatibility do
  @moduledoc "Pure required-capability and cross-provider history checks before routing."

  @doc "Freeze request requirements and reject unsupported cross-provider metadata conversion."
  def prepare(config, messages, options) do
    providers =
      config.targets
      |> Enum.map(&(&1.model |> String.split(":", parts: 2) |> hd()))
      |> Enum.uniq()

    history =
      case messages do
        %ReqLLM.Context{messages: history} -> history
        history when is_list(history) -> history
        _ -> []
      end

    tools =
      case messages do
        %ReqLLM.Context{tools: tools} -> tools
        _ -> options[:tools]
      end

    required =
      config.required_capabilities ++
        if(tools in [nil, []], do: [], else: [:tools]) ++
        if(options[:output] || options[:response_format], do: [:structured_output], else: []) ++
        content_requirements(history)

    cond do
      length(providers) > 1 && Enum.any?(history, &provider_metadata?/1) ->
        {:error,
         Aikido.AI.Proxy.Errors.Configuration.exception(
           reason: :cross_provider_history_not_supported
         )}

      length(providers) > 1 && options[:provider_options] not in [nil, [], %{}] ->
        {:error,
         Aikido.AI.Proxy.Errors.Configuration.exception(
           reason: :cross_provider_options_not_supported
         )}

      true ->
        {:ok, %{config | required_capabilities: Enum.uniq(required)}}
    end
  end

  defp provider_metadata?(message) when is_map(message) do
    metadata = Map.get(message, :metadata) || %{}

    provider_metadata =
      if is_map(metadata), do: Map.drop(metadata, [:aikido_proxy, "aikido_proxy"]), else: metadata

    Map.get(message, :reasoning_details) not in [nil, %{}, []] ||
      provider_metadata not in [nil, %{}, []] ||
      Map.get(message, :provider_meta) not in [nil, %{}, []]
  end

  defp provider_metadata?(_), do: false

  defp content_requirements(history) do
    Enum.flat_map(history, fn message ->
      if is_map(message) do
        Enum.flat_map(List.wrap(Map.get(message, :content)), fn
          %{type: type} when type in [:image, :image_url] -> [:vision]
          %{type: type} when type in [:audio, :video, :file] -> [type]
          _ -> []
        end)
      else
        []
      end
    end)
  end
end
