defmodule Aikido.AiReact.Checkpoint do
  @moduledoc "Pure snapshot projection and restoration of ReAct state after native context preparation."

  @doc "Remove transient run data while retaining durable conversation attributes."
  def externalize(state),
    do:
      Map.merge(state, %{
        handoff_pending: nil,
        prepared_tools: nil,
        opening_messages: [],
        todo_verification_pending: false,
        todo_idle_reminder: nil,
        todo_verifier_data: nil,
        tool_refresh_pending: false,
        tools_resume: nil,
        hooks_pending: %{},
        hook_terminal: nil,
        run_scope: %{},
        stream_receipt: nil,
        streaming_text: "",
        streaming_thinking: ""
      })

  @doc "Restore a fresh identity with the prepared conversation and token estimate."
  def reinstate_fresh(state, context, estimated_tokens),
    do: Aikido.AiReact.Conversation.replace_context(externalize(state), context, estimated_tokens)

  @doc "Interrupt in-flight work and reset transient state without replaying effects."
  def reinstate(state, context, estimated_tokens) do
    state =
      if Map.get(state, :status) in [:setup, :running, :waiting],
        do: Map.merge(state, %{status: :failed, error: :interrupted}),
        else: state

    state = Aikido.AiReact.Conversation.replace_context(state, context, estimated_tokens)

    state
    |> externalize()
    |> Map.merge(%{pending_tool_calls: [], tool_results_received: []})
  end
end
