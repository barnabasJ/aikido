defmodule Aikido.AI.Proxy.RequestOptions do
  @moduledoc "Generation data and transient native SDK diagnostics at proxy request boundaries."
  alias Aikido.AI.Proxy.Config

  @generation ~w(max_tokens temperature top_p top_k seed stop frequency_penalty presence_penalty reasoning_effort telemetry provider_options tool_choice output response_format)a

  @doc "Validate generation options that can be retained in agent configuration."
  def persisted(options), do: validate(options, :persisted)

  @doc "Validate native request options, including transient tools and existing Req/Finch diagnostic hooks."
  def transient(options), do: validate(options, :transient)

  @doc "Validate only transient native Req/Finch diagnostic options returned by an application resolver."
  def diagnostics(options) when is_list(options) do
    if Keyword.keyword?(options) &&
         Enum.all?(options, fn {key, _} = option ->
           key in [:on_finch_request, :req_http_options] && valid_option?(option, :transient)
         end), do: :ok, else: {:error, :invalid_proxy_diagnostics}
  end

  def diagnostics(_), do: {:error, :invalid_proxy_diagnostics}

  @doc "Compose existing native diagnostic hooks without replacing caller plugins or hooks."
  def merge_diagnostics(options, diagnostics) do
    Enum.reduce(diagnostics, options, fn
      {:on_finch_request, callback}, options ->
        Keyword.update(options, :on_finch_request, callback, fn existing ->
          fn request -> callback.(existing.(request)) end
        end)

      {:req_http_options, http}, options ->
        plugins = Keyword.get(normalize_http(http), :plugins, [])

        Keyword.update(options, :req_http_options, [plugins: plugins], fn existing ->
          Keyword.update(normalize_http(existing), :plugins, plugins, &(&1 ++ plugins))
        end)
    end)
  end

  @doc "Whether caller options compete with the proxy's request and HTTP execution policy."
  def competing_policy?(options) do
    Enum.any?(Keyword.keys(options), &(&1 in [:retry, :max_retries])) ||
      competing_http_policy?(normalize_http(Keyword.get(options, :req_http_options, [])))
  end

  defp competing_http_policy?(options) when is_list(options) do
    Keyword.keyword?(options) &&
      Enum.any?(
        Keyword.keys(options),
        &(&1 in [
            :retry,
            :max_retries,
            :retry_delay,
            :retry_safe,
            :redirect,
            :max_redirects,
            :cache,
            :receive_timeout,
            :connect_options
          ])
      )
  end

  defp competing_http_policy?(_), do: false

  @doc "Retain native diagnostic plugins while enforcing the proxy's HTTP retry and redirect policy."
  def http_options(options) do
    options
    |> Keyword.get(:req_http_options, [])
    |> normalize_http()
    |> Keyword.merge(retry: false, redirect: false)
  end

  defp validate(options, mode) when is_list(options) do
    if Keyword.keyword?(options) && Enum.all?(options, &valid_option?(&1, mode)),
      do: :ok,
      else: {:error, :invalid_proxy_options}
  end

  defp validate(_, _), do: {:error, :invalid_proxy_options}

  defp valid_option?({:tools, value}, :transient), do: is_nil(value) || is_list(value)
  defp valid_option?({:on_finch_request, callback}, :transient), do: is_function(callback, 1)

  defp valid_option?({:req_http_options, options}, :transient) do
    options = normalize_http(options)

    Keyword.keyword?(options) &&
      Enum.all?(options, fn
        {:plugins, plugins} when is_list(plugins) -> Enum.all?(plugins, &plugin?/1)
        _ -> false
      end)
  end

  defp valid_option?({key, value}, _mode),
    do: key in @generation && Config.safe_option?(key, value)

  defp plugin?(value) when is_atom(value), do: value not in [nil, true, false]
  defp plugin?(value), do: is_function(value, 1)

  defp normalize_http(options) when is_map(options) and not is_struct(options),
    do: Map.to_list(options)

  defp normalize_http(options) when is_list(options), do: options
  defp normalize_http(_), do: :invalid
end
