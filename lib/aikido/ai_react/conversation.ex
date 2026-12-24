defmodule Aikido.AiReact.Conversation do
  @moduledoc """
  Maintains ReAct conversation history together with its cached token counts.

  Appending messages updates only their token cost; replacing history refreshes
  the full estimate. Interrupted tool calls receive matching error results so
  the next request contains valid model history. Provider usage counts and
  estimated input size live here because both describe this conversation.
  """

  alias ReqLLM.Context
  alias ReqLLM.Message
  alias ReqLLM.Message.ContentPart
  alias ReqLLM.ToolCall

  # Code/JSON/paths tokenize at ~3 chars/token vs ~4 for prose
  @chars_per_token 3
  # Overhead per message for role markers, special tokens, JSON framing
  @entry_overhead_tokens 10
  # Base overhead for tool/function definitions sent with every API call
  @base_overhead_tokens 300

  # --- Token Estimation ---

  @doc """
  Estimate total token count for a context (all messages + base overhead).

  Because `ReqLLM.Context` represents the system prompt as a regular `:system`
  message, we just walk every message — there is no separate `system_prompt`
  field to account for.
  """
  @spec estimate_tokens(context :: Context.t()) :: non_neg_integer()
  def estimate_tokens(%Context{messages: messages}) do
    message_tokens = messages |> Enum.map(&estimate_message_tokens/1) |> Enum.sum()
    message_tokens + @base_overhead_tokens
  end

  @doc "Replace model context and refresh its cached estimate; prior provider counts no longer apply."
  def replace_context(state, context),
    do: replace_context(state, context, if(context, do: estimate_tokens(context), else: 0))

  @doc "Replace context using its already computed token estimate, preserving unrelated conversation state."
  def replace_context(state, context, estimated_tokens) do
    Map.merge(state, %{
      context: context,
      estimated_tokens: estimated_tokens,
      last_input_tokens: nil,
      last_input_estimate: nil,
      last_input_shape: nil,
      # The replaced history no longer exists in the context; the accepted
      # window (messages appended since the consuming side last observed the
      # run state) restarts with this replacement.
      appended_messages: []
    })
  end

  @doc "Append one message and count only that message against the cached estimate."
  def append_message(state, %Message{} = message) do
    tokens =
      case Map.get(state, :estimated_tokens) do
        tokens when is_integer(tokens) and tokens >= @base_overhead_tokens -> tokens
        _ -> estimate_tokens(state.context)
      end

    Map.merge(state, %{
      context: Context.append(state.context, message),
      estimated_tokens: tokens + estimate_message_tokens(message),
      # Producer-exposed accepted-message window: every TRANSCRIPT append
      # records itself here IN ORDER, so a consumer can journal exactly the
      # accepted complete entries without diffing or re-walking retained
      # history. INTERNAL prompts (run plumbing, marked metadata) reach the
      # context but never the window — they are not conversation transcript.
      appended_messages: accepted_window_entry(state, message)
    })
  end

  defp accepted_window_entry(state, message) do
    window = Map.get(state, :appended_messages, [])
    if internal_prompt?(message), do: window, else: window ++ [message]
  end

  # Internal run plumbing (todo continuation requests and similar nudges) is
  # model-visible but is not conversation transcript: mark the metadata and
  # the accepted window excludes it.
  defp internal_prompt?(%Message{metadata: %{aikido_internal_prompt: true}}), do: true

  defp internal_prompt?(%Message{metadata: %{"aikido_internal_prompt" => true}}), do: true

  defp internal_prompt?(_message), do: false

  @doc "Append messages in order, updating the estimate for each new message."
  def append_messages(state, messages),
    do: Enum.reduce(messages, state, fn message, state -> append_message(state, message) end)

  @doc """
  Estimate token count for a single message.
  """
  @spec estimate_message_tokens(message :: Message.t()) :: non_neg_integer()
  def estimate_message_tokens(%Message{} = message) do
    content_tokens = estimate_content_tokens(message.content)
    tool_calls_tokens = estimate_tool_calls_tokens(message.tool_calls)
    name_tokens = estimate_string_tokens(message.name)
    id_tokens = estimate_string_tokens(message.tool_call_id)

    content_tokens + tool_calls_tokens + name_tokens + id_tokens + @entry_overhead_tokens
  end

  @doc """
  Project the input size of the next model request.

  With a provider-measured input count and the conversation estimate recorded
  when that count was adopted, the projection is the measured count plus the
  estimated growth appended since. Content the estimate covers but the provider
  never received (for example thinking that an encoder drops) therefore cannot
  inflate the projection, while providers that replay such content report it in
  their own count. Without a measurement, or with a measurement whose estimate
  was not recorded, the greater of the measurement and the estimate applies.
  """
  def input_token_count(state) do
    estimated = Map.get(state, :estimated_tokens, 0)

    case {Map.get(state, :last_input_tokens), Map.get(state, :last_input_estimate)} do
      {measured, at_measurement} when is_integer(measured) and is_integer(at_measurement) ->
        measured + max(estimated - at_measurement, 0)

      {measured, _} ->
        max(measured || 0, estimated)
    end
  end

  @doc """
  Read the full positive prompt-token count from native provider usage metadata.

  `ReqLLM.Usage` keeps each provider's counting rule for `:input_tokens`. When
  it reports that input excludes prompt-cache reads and writes, those counters
  are added so the result is the whole prompt the provider measured.
  """
  def provider_input_tokens(usage) when is_map(usage) do
    normalized = ReqLLM.Usage.normalize(usage)

    case Map.get(normalized, :input_tokens) do
      input when is_integer(input) and input >= 0 ->
        positive_count(input + uncounted_cache_tokens(normalized))

      _ ->
        nil
    end
  end

  def provider_input_tokens(_), do: nil

  defp uncounted_cache_tokens(%{input_includes_cached: false} = usage),
    do: cache_count(usage, :cache_read_tokens) + cache_count(usage, :cache_write_tokens)

  defp uncounted_cache_tokens(_usage), do: 0

  defp cache_count(usage, key) do
    case Map.get(usage, key) do
      count when is_integer(count) and count > 0 -> count
      _ -> 0
    end
  end

  defp positive_count(count) when count > 0, do: count
  defp positive_count(_count), do: nil

  defp estimate_string_tokens(nil), do: 0

  defp estimate_string_tokens(text) when is_binary(text),
    do: div(byte_size(text), @chars_per_token)

  defp estimate_content_tokens(nil), do: 0

  defp estimate_content_tokens(parts) when is_list(parts) do
    Enum.reduce(parts, 0, fn part, acc ->
      acc + estimate_content_part_tokens(part)
    end)
  end

  defp estimate_content_part_tokens(%ContentPart{type: type, text: text})
       when type in [:text, :thinking] and is_binary(text) do
    div(byte_size(text), @chars_per_token)
  end

  defp estimate_content_part_tokens(%ContentPart{}), do: 0

  defp estimate_content_part_tokens(_), do: 0

  defp estimate_tool_calls_tokens(nil), do: 0
  defp estimate_tool_calls_tokens([]), do: 0

  defp estimate_tool_calls_tokens(tool_calls) when is_list(tool_calls) do
    Enum.reduce(tool_calls, 0, fn tc, acc ->
      acc + estimate_tool_call_tokens(tc) + @entry_overhead_tokens
    end)
  end

  defp estimate_tool_call_tokens(%ToolCall{function: %{name: name, arguments: args}}) do
    name_tokens = estimate_string_tokens(name)
    args_tokens = estimate_string_tokens(args_to_json(args))
    name_tokens + args_tokens
  end

  defp estimate_tool_call_tokens(tc) when is_map(tc) do
    name = data_value(tc, :name)
    args = data_value(tc, :arguments)
    name_tokens = estimate_string_tokens(name)
    args_tokens = estimate_string_tokens(args_to_json(args))
    name_tokens + args_tokens
  end

  defp estimate_tool_call_tokens(_), do: 0

  defp args_to_json(nil), do: nil
  defp args_to_json(args) when is_binary(args), do: args
  defp args_to_json(args), do: Jason.encode!(args)

  @doc "Close an interrupted final tool batch so the next user turn has valid history."
  def append_interrupted_tool_results(context) do
    # Builtins are provider observations; exclude them only from pending-call detection.
    context.messages
    |> Enum.map(fn
      %{role: :assistant, tool_calls: calls} = message when is_list(calls) ->
        %{message | tool_calls: Enum.reject(calls, &ToolCall.builtin?/1)}

      message ->
        message
    end)
    |> AshAi.ToolLoop.pending_tool_calls()
    |> Enum.reduce(context, fn call, context ->
      Context.append(
        context,
        Context.tool_result(
          call.id,
          call.name,
          Jason.encode!(%{error: "interrupted before a result was recorded"})
        )
      )
    end)
  end

  defp data_value(data, key), do: Map.get(data, key, Map.get(data, to_string(key)))

  @doc """
  Extract the accepted-message window from the run state, leaving the state
  clean. The window collects the messages each append accepted (in order);
  the caller turns it into its transition-local output and never persists it.
  """
  def take_appended(state) do
    accepted = Map.get(state, :appended_messages, [])
    {accepted, Map.delete(state, :appended_messages)}
  end

  @doc """
  The transition-local output for an action that appended through this
  module: `%{accepted_messages: [...]}` when the window is non-empty, `{}`
  otherwise (stale/no-op transitions stay silent).
  """
  def accepted_output(state) do
    case take_appended(state) do
      {[], _clean} -> %{}
      {accepted, _clean} -> %{accepted_messages: accepted}
    end
  end
end
