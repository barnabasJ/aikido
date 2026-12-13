defmodule Aikido.AiReact.RunState do
  @moduledoc """
  Initializes and settles the state of a ReAct run.

  Opening a run applies its configuration, prepares conversation history and
  returns a tool-setup descriptor. Settling a proposed transition consults
  `Aikido.AiReact.TodoRequirements` and clears transient tools and handoff data
  only when the resulting run is completed or failed. Every operation is pure.
  """
  alias Aikido.AiReact.{Conversation, UserMessage}

  @doc "Initialize conversation state and request tool setup before the first model call."
  def begin_run(data, state) do
    state = state || %{}

    with {:ok, configuration} <- resolve_configuration(data, state) do
      state
      |> refresh_conversation(configuration.system_prompt)
      |> append_opening_messages(UserMessage.content(data.query, data[:content_parts] || []))
      |> reset_run(data, configuration)
      |> request_tool_setup()
      |> arm_run_deadline()
    end
  end

  defp arm_run_deadline({:ok, %{deadline_at: deadline} = state, directives})
       when is_integer(deadline) do
    timer = %Aikido.AiReact.Directives.CheckRunDeadline{
      request_id: state.request_id,
      deadline_at: deadline
    }

    {:ok, state, [timer | directives]}
  end

  defp arm_run_deadline(result), do: result

  @doc "Resolve todo-dependent run status and discard finished-run resources in a planned transition."
  def resolve_run_outcome(result, input, options \\ [])

  def resolve_run_outcome({:ok, state, []} = unchanged, input, _options)
      when state == input.arguments.state, do: unchanged

  def resolve_run_outcome({:ok, %{status: :completed} = state, effects}, input, options) do
    agent_state = (input.context.aikido[:agent] && input.context.aikido.agent.state) || %{}

    {state, directives} =
      Aikido.AiReact.TodoRequirements.plan_run_outcome(state, agent_state, options)

    state =
      if state.options.completion == :tasks,
        do: Aikido.Team.TaskCompletion.await_background_results(state, agent_state),
        else: state

    state = clear_tools_and_handoff(state)
    {:ok, state, effects ++ directives}
  end

  def resolve_run_outcome({:ok, %{status: :failed} = state, directives}, _input, _options) do
    {:ok, clear_tools_and_handoff(state), directives}
  end

  def resolve_run_outcome(result, _input, _options), do: result

  @doc "Discard prepared tools and pending handoff only after a run completes or fails."
  def clear_tools_and_handoff(%{status: status} = state) when status in [:completed, :failed] do
    Map.merge(state, %{
      prepared_tools: nil,
      stream_receipt: nil,
      todo_verification_pending: false,
      handoff_pending: nil,
      tools_resume: nil,
      tool_refresh_pending: false
    })
  end

  def clear_tools_and_handoff(state), do: state

  @doc "Resume a waiting conversation with incoming text, preserving its request, deadline and tool registry."
  def resume_waiting_run(state, text) do
    state =
      state
      |> Conversation.append_message(ReqLLM.Context.user(text))
      |> Map.update(:opening_messages, [text], &(&1 ++ [text]))
      |> Map.merge(%{
        status: :running,
        result: nil,
        streaming_text: "",
        streaming_thinking: "",
        todo_idle_reminder: nil
      })

    Aikido.AiReact.HookQueue.queue_before_model_hooks(state, model_turn_directive(state))
  end

  @doc "Request a model turn to consume queued messages through the existing hook pipeline."
  def resume_queued_messages(state) do
    state
    |> Map.merge(%{status: :running, result: nil, streaming_text: "", streaming_thinking: ""})
    |> request_model_turn()
  end

  @doc "Describe the next model turn using this run’s prepared tools and conversation."
  def request_model_turn(state) do
    {:ok, state, [model_turn_directive(state)]}
  end

  defp model_turn_directive(state) do
    {tools, _registry} = state.prepared_tools

    %Aikido.AiReact.Directives.LLMCall{
      proxy_affinity: Map.get(state, :proxy_affinity),
      tools: tools,
      client: state.client,
      model: state.model,
      context: state.context,
      request_id: state.request_id,
      deadline_at: Map.get(state, :deadline_at),
      llm_opts: state.llm_opts,
      options: state.options,
      iteration: state.iteration + 1
    }
  end

  defp resolve_configuration(data, state) do
    model = data[:model] || Map.get(state, :model)

    if is_nil(model) do
      {:error, :no_model}
    else
      Aikido.AI.Proxy.AgentConfiguration.validate(%{
        model: model,
        tools: data[:tools] || Map.get(state, :tools) || [],
        system_prompt: data[:system_prompt] || Map.get(state, :system_prompt),
        max_iterations: data[:max_iterations] || Map.get(state, :max_iterations) || 10,
        llm_opts: Keyword.merge(Map.get(state, :llm_opts) || [], data[:llm_opts] || []),
        client: data[:client] || Map.get(state, :client) || ReqLLM.Generation,
        hooks: data[:hooks] || Map.get(state, :hooks) || [],
        options: data[:options] || Map.get(state, :options) || %Aikido.AiReact.Options{},
        tool_options: data[:tool_options] || Map.get(state, :tool_options, otp_app: :aikido),
        tool_context: Map.merge(Map.get(state, :tool_context) || %{}, data[:tool_context] || %{})
      })
    end
  end

  defp refresh_conversation(state, system_prompt) do
    context =
      case Map.get(state, :context) do
        %ReqLLM.Context{} = context -> context
        _ -> ReqLLM.Context.new()
      end
      |> Conversation.append_interrupted_tool_results()
      |> replace_system_prompt(system_prompt)

    cached = Map.get(state, :estimated_tokens)

    if Map.get(state, :context) == context && is_integer(cached) && cached > 0,
      do: state,
      else: Conversation.replace_context(state, context)
  end

  defp replace_system_prompt(context, system_prompt) do
    messages = Enum.reject(context.messages, &(&1.role == :system))
    system = if system_prompt, do: [ReqLLM.Context.system(system_prompt)], else: []
    %{context | messages: system ++ messages}
  end

  defp append_opening_messages(state, query) do
    messages =
      state
      |> Map.get(:queued_messages, [])
      |> Enum.concat([query])
      |> Enum.map(&ReqLLM.Context.user/1)

    Conversation.append_messages(state, messages)
  end

  defp reset_run(state, data, configuration) do
    state
    |> Map.merge(configuration)
    |> Map.merge(%{
      status: :setup,
      todo_continuations: 0,
      todo_idle_reminder: nil,
      todo_verifier_data: nil,
      todo_verification_pending: false,
      request_id: data.request_id,
      run_metadata: data[:metadata] || %{},
      deadline_at: get_in(data, [:metadata, :aikido_deadline_at]),
      prepared_tools: nil,
      tool_refresh_pending: false,
      tools_resume: nil,
      handoff_pending: nil,
      handoff_count: 0,
      handoff_regenerations: 0,
      last_handoff: nil,
      handoff_response: nil,
      opening_messages:
        Map.get(state, :queued_messages, []) ++
          [UserMessage.content(data.query, data[:content_parts] || [])],
      queued_messages: [],
      streaming_text: "",
      streaming_thinking: "",
      stream_attempt: 0,
      model_attempts: [],
      usage: %{},
      iteration: 0,
      result: nil,
      error: nil,
      pending_tool_calls: [],
      tool_results_received: [],
      previous_tool_signature: nil,
      tool_error_streak: 0,
      tool_batch_history: [],
      hooks_pending: %{},
      hook_sequence: 0,
      hook_context: [],
      hook_errors: [],
      hook_terminal: nil
    })
  end

  @doc "Enter setup and request a new, correlated native tool preparation generation."
  def request_tool_setup(state) do
    generation = Map.get(state, :tools_generation, 0) + 1

    state =
      Map.merge(state, %{
        status: :setup,
        prepared_tools: nil,
        tools_generation: generation,
        tool_refresh_pending: false
      })

    directive = %Aikido.AiReact.Directives.PrepareTools{
      deadline_at: Map.get(state, :deadline_at),
      options: state.options,
      generation: generation,
      metadata: state.run_metadata,
      tool_context: state.tool_context,
      tools: state.tools,
      tool_options: state.tool_options,
      request_id: state.request_id
    }

    {:ok, state, [directive]}
  end
end
