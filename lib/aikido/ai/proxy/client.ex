defmodule Aikido.AI.Proxy.Client do
  @moduledoc "ReAct client adapter with explicit transient receiver scope and the original cutoff."
  @behaviour Aikido.AiReact.Client

  @impl true
  def generate_text(config, messages, options),
    do: call(:generate_text, config, messages, options)

  @impl true
  def stream_text(config, messages, options), do: call(:stream_text, config, messages, options)

  defp call(operation, config, messages, options) when is_list(options) do
    if Keyword.keyword?(options) && !Keyword.has_key?(options, :inline_credentials),
      do: invoke(operation, config, messages, options),
      else: invalid_options()
  end

  defp call(_, _, _, _), do: invalid_options()

  defp invalid_options,
    do: {:error, Aikido.AI.Proxy.Errors.Configuration.exception(reason: :invalid_options)}

  defp invoke(operation, config, messages, options) do
    {controls, options} = Keyword.pop(options, :aikido_proxy_controls, [])
    {deadline, options} = Keyword.pop(options, :total_deadline_at)

    if valid_controls?(controls) do
      controls =
        if is_integer(deadline), do: Keyword.put(controls, :deadline_at, deadline), else: controls

      apply(Aikido.AI.Proxy, operation, [config, messages, options ++ controls])
    else
      invalid_options()
    end
  end

  defp valid_controls?(controls) when is_list(controls),
    do: Keyword.keyword?(controls) && !Keyword.has_key?(controls, :inline_credentials)

  defp valid_controls?(_), do: false
end
