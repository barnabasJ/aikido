defmodule Aikido.AiReact.Actions.LlmTurn do
  @moduledoc "Adopts model responses, accumulates usage and continues with tools or queued messages."
  use Ash.Resource.Actions.Implementation

  alias Aikido.AiReact.Conversation
  alias Aikido.AiReact.RunState

  @impl true
  def run(input, _opts, _context) do
    with {:ok, state, directives} <- process_model_response(input) do
      # Transition-local output: the accepted complete messages this turn
      # appended (model message + any hook-injected entries), for a composed
      # consumer staged on the same signal. Never persisted into slice state.
      changes =
        if state == input.arguments.state,
          do: %{},
          else: Map.take(state, Enum.map(Ash.Resource.Info.attributes(input.resource), & &1.name))

      Aikido.Types.ActionResult.new(
        changes: changes,
        directives: directives,
        outputs: Conversation.accepted_output(state)
      )
    end
  end

  defp process_model_response(input) do
    state = input.arguments.state
    response = input.arguments.turn

    if accepts_model_response?(state, input.arguments) do
      turn = ReqLLM.Response.classify(response)

      state
      |> Aikido.AI.Proxy.Affinity.adopt(response)
      |> accumulate_usage(response)
      |> record_response_content(turn)
      |> append_model_message(response)
      |> continue_from_classified_response(turn)
      |> RunState.resolve_run_outcome(input, final_answer?: true)
      |> Aikido.AiReact.HookQueue.queue_event_hooks_if_changed(
        input,
        :after_model,
        model_hook_payload(input.arguments)
      )
    else
      {:ok, state, []}
    end
  end

  defp accepts_model_response?(state, data) do
    is_nil(Map.get(state, :hook_terminal)) && not state.todo_verification_pending &&
      state.status == :running &&
      is_nil(Map.get(state, :handoff_pending)) && state.request_id == data.request_id &&
      (is_nil(data[:iteration]) || data.iteration == state.iteration + 1)
  end

  defp accumulate_usage(state, response) do
    usage = ReqLLM.Response.usage(response) || %{}

    accumulated =
      Map.merge(Map.get(state, :usage, %{}), usage, fn _key, old, new ->
        if is_number(old) && is_number(new), do: old + new, else: new
      end)

    measured = Conversation.provider_input_tokens(usage)

    # Adoption precedes appending this response, so the current estimate still
    # describes the conversation the provider measured.
    Map.merge(state, %{
      usage: accumulated,
      last_input_tokens: measured,
      last_input_estimate: if(measured, do: Map.get(state, :estimated_tokens))
    })
  end

  defp record_response_content(state, turn) do
    Map.merge(state, %{
      streaming_text: turn.text,
      streaming_thinking: turn.thinking,
      stream_attempt: 0,
      stream_receipt: nil
    })
  end

  defp append_model_message(state, response) do
    state
    |> Conversation.append_message(Aikido.AI.Proxy.Provenance.message(response))
    |> Map.update!(:iteration, &(&1 + 1))
  end

  defp continue_from_classified_response(state, %{finish_reason: :length}) do
    error =
      Aikido.AiReact.Errors.OutputTruncated.exception(
        max_tokens: Keyword.get(state.llm_opts, :max_tokens)
      )

    {:ok, %{state | status: :failed, result: nil, error: error}, []}
  end

  defp continue_from_classified_response(state, %{type: :final_answer, text: text}) do
    if Map.get(state, :queued_messages, []) != [] && state.iteration < state.max_iterations do
      RunState.resume_queued_messages(state)
    else
      complete_run(state, text)
    end
  end

  defp continue_from_classified_response(state, %{
         type: :tool_calls,
         tool_calls: calls,
         text: text
       }) do
    calls = Enum.reject(calls, &ReqLLM.ToolCall.flagged_builtin?/1)

    cond do
      calls == [] ->
        continue_from_classified_response(state, %{type: :final_answer, text: text})

      state.iteration >= state.max_iterations ->
        {:ok, %{state | status: :failed, result: nil, error: :max_iterations}, []}

      true ->
        state
        |> record_pending_batch(calls)
        |> request_tool_executions()
    end
  end

  defp complete_run(state, answer) do
    {:ok, %{state | status: :completed, result: answer}, []}
  end

  defp record_pending_batch(state, calls) do
    %{state | pending_tool_calls: calls, tool_results_received: []}
  end

  defp request_tool_executions(state) do
    {_tools, registry} = state.prepared_tools

    directives =
      Enum.map(state.pending_tool_calls, fn call ->
        %Aikido.AiReact.Directives.ToolExec{
          options: Map.get(state, :options, %{}),
          tool_call: call,
          registry: registry,
          tool_context: Map.get(state, :tool_context, %{}),
          deadline_at: Map.get(state, :deadline_at),
          request_id: state.request_id
        }
      end)

    {:ok, state, directives}
  end

  defp model_hook_payload(data) do
    data
    |> Map.take([:query, :tool_call_id, :name, :content, :reason, :metadata])
    |> Map.put(:turn, Map.from_struct(data.turn))
  end
end
