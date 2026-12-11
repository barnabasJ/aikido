defmodule Aikido.AI.Proxy do
  @moduledoc """
  Native ReqLLM calls with explicit ordered safe fallback and fresh scoped credentials.

  Supply reference-only `Config` data. Runtime options are separate: `:scope`,
  `:deadline_at`, `:instance`, and standalone-only `:inline_credentials` keyed by
  configured target ID. Inline authentication stays in this caller's stack and is
  delivered privately to the selected worker; it never enters a signal or agent.
  """
  alias Aikido.AI.Proxy.{Config, RequestAgent, Routing}
  alias Aikido.AI.Proxy.Errors.RequestFailed
  alias Aikido.{AgentServer, Signal}
  require Ash.Tracer

  @controls_schema [
    correlation: [type: :map, default: %{}],
    scope: [type: :any, default: %{}],
    deadline_at: [type: :integer],
    instance: [type: :atom, default: Aikido.Default],
    inline_credentials: [type: :map, default: %{}],
    session_key: [type: :string],
    affinity: [type: :any]
  ]

  @doc "Generate one native text response under one request budget."
  def generate_text(configuration, messages, options \\ [])

  def generate_text(configuration, messages, options) when is_list(options) do
    prepare(configuration, messages, options, :buffered)
  end

  def generate_text(_, _, _),
    do: {:error, Aikido.AI.Proxy.Errors.Configuration.exception(reason: :invalid_options)}

  @doc "Open a native lazy stream under the same request budget and cancellation lifetime."
  def stream_text(configuration, messages, options \\ [])

  def stream_text(configuration, messages, options) when is_list(options) do
    prepare(configuration, messages, options, :stream)
  end

  def stream_text(_, _, _),
    do: {:error, Aikido.AI.Proxy.Errors.Configuration.exception(reason: :invalid_options)}

  defp prepare(configuration, messages, options, mode) do
    if Keyword.keyword?(options),
      do: prepare_request(configuration, messages, options, mode),
      else: {:error, Aikido.AI.Proxy.Errors.Configuration.exception(reason: :invalid_options)}
  end

  defp prepare_request(configuration, messages, options, mode) do
    started_at = System.system_time(:millisecond)
    {runtime, generation} = Keyword.split(options, Keyword.keys(@controls_schema))

    with {:ok, config} <- Config.validate(configuration),
         {:ok, controls} <- Spark.Options.validate(runtime, @controls_schema),
         :ok <- validate_generation(generation),
         true <- Config.reference_data?(controls[:correlation]),
         deadline =
           min(
             started_at + config.policy.timeout_ms,
             controls[:deadline_at] || started_at + config.policy.timeout_ms
           ),
         {:ok, context} <- ReqLLM.Context.normalize(messages, generation),
         {:ok, request_config} <-
           Aikido.AI.Proxy.RequestCompatibility.prepare(config, context, generation),
         {:ok, target_order, affinity_key} <-
           Aikido.AI.Proxy.Affinity.plan(
             config,
             controls[:session_key],
             controls[:affinity],
             request_config.required_capabilities
           ) do
      config = request_config
      scope = scope_options(controls[:scope])

      tracers =
        Signal.tracers(
          %Signal{type: "ai.proxy.request", scope: Map.new(scope)},
          controls[:instance]
        )

      controls =
        controls
        |> Keyword.put(:scope, Map.new(Keyword.put(scope, :tracer, tracers)))
        |> Keyword.put(:deadline_at, deadline)

      Ash.Tracer.span {:custom, :aikido_proxy_request}, "aikido_proxy_request", tracers do
        Ash.Tracer.set_metadata(tracers, {:custom, :aikido_proxy_request}, %{
          proxy_revision: config.id,
          mode: mode
        })

        run(config, context, generation, controls, mode, target_order, affinity_key)
      end
    else
      {:error, %Spark.Options.ValidationError{}} ->
        {:error, Aikido.AI.Proxy.Errors.Configuration.exception(reason: :invalid_options)}

      false ->
        {:error, Aikido.AI.Proxy.Errors.Configuration.exception(reason: :invalid_options)}

      {:error, reason} when is_atom(reason) ->
        {:error, Aikido.AI.Proxy.Errors.Configuration.exception(reason: reason)}

      error ->
        error
    end
  end

  defp validate_generation(options) do
    if Aikido.AI.Proxy.RequestOptions.competing_policy?(options) do
      {:error, Aikido.AI.Proxy.Errors.Configuration.exception(reason: :retry_policy_conflict)}
    else
      validate_generation_data(options)
    end
  end

  defp validate_generation_data(options) do
    case Aikido.AI.Proxy.RequestOptions.transient(options) do
      :ok ->
        :ok

      {:error, _} ->
        {:error, Aikido.AI.Proxy.Errors.Configuration.exception(reason: :invalid_options)}
    end
  end

  defp run(config, messages, generation, controls, mode, target_order, affinity_key) do
    now = System.system_time(:millisecond)

    deadline =
      min(
        now + config.policy.timeout_ms,
        controls[:deadline_at] || now + config.policy.timeout_ms
      )

    id = Ash.UUIDv7.generate()
    scope = scope_options(controls[:scope])

    context =
      Map.merge(Keyword.get(scope, :context, %{}), %{
        aikido_runtime_options: [instance: controls[:instance], restart?: false]
      })

    scope = Keyword.put(scope, :context, context)

    with {:ok, reference} <-
           command(
             :start,
             %{
               id: id,
               config: config,
               request: %{
                 Routing.initial(config, id, deadline)
                 | remaining_targets: target_order,
                   correlation:
                     controls[:correlation]
                     |> then(fn correlation ->
                       if affinity_key,
                         do: Map.put(correlation, :affinity_key, affinity_key),
                         else: correlation
                     end)
               }
             },
             scope
           ) do
      result =
        try do
          if mode == :stream do
            Aikido.AI.Proxy.StreamSession.open(
              reference.pid,
              id,
              deadline,
              messages,
              generation,
              controls,
              scope
            )
          else
            wait_for_request(
              reference.pid,
              id,
              deadline,
              messages,
              generation,
              controls[:inline_credentials],
              scope,
              mode
            )
          end
        catch
          :exit, _ -> {:error, RequestFailed.exception(request_id: id, result: :expired)}
        end

      unless match?({:ok, %ReqLLM.StreamResponse{}}, result),
        do: command(:stop, %{agent: reference}, scope)

      result
    end
  end

  defp wait_for_request(pid, id, deadline, messages, generation, transient, scope, mode) do
    selector = fn runtime ->
      state = runtime.agent.state.state

      if state.request.status == :terminal do
        if state.request.result == :success,
          do:
            {:ok,
             {:proxy_success, state.request.last_outcome.attempt,
              state.request.last_outcome.target_id}},
          else:
            {:error,
             RequestFailed.exception(
               request_id: id,
               result: state.request.result,
               failure_kind: state.request.last_outcome && state.request.last_outcome.kind,
               attempt: state.request.last_outcome && state.request.last_outcome.attempt,
               target_id: state.request.last_outcome && state.request.last_outcome.target_id
             )}
      else
        :skip
      end
    end

    with {:ok, subscription} <-
           AgentServer.subscribe(pid, "ai.proxy.**", selector,
             once: true,
             timeout: max(1, deadline - System.system_time(:millisecond))
           ) do
      monitor = Process.monitor(pid)

      signal =
        Signal.new!("ai.proxy.begin", %{
          owner: self(),
          mode: mode,
          now: System.system_time(:millisecond)
        })
        |> Signal.put_ctx(Map.new(scope))

      AgentServer.cast(pid, signal)

      try do
        input =
          Aikido.AI.Proxy.RequestInput.new(messages, generation, transient)
          |> Map.merge(%{response: nil, failure: nil, accepted: nil})

        receive_result(pid, id, deadline, input, subscription, monitor, scope)
      after
        Process.demonitor(monitor, [:flush])
        if Process.alive?(pid), do: AgentServer.unsubscribe(pid, subscription)
      end
    end
  end

  defp receive_result(
         _pid,
         _id,
         _deadline,
         %{response: {attempt, target, response}, accepted: {attempt, target}},
         _subscription,
         _monitor,
         _scope
       ),
       do: {:ok, response}

  defp receive_result(
         pid,
         id,
         deadline,
         transient,
         subscription,
         monitor,
         scope
       ) do
    receive do
      {:aikido_proxy_input, ^id, key, worker, target} ->
        transient = Aikido.AI.Proxy.RequestInput.reply(transient, key, worker, target)

        receive_result(pid, id, deadline, transient, subscription, monitor, scope)

      {:aikido_proxy_response, ^id, attempt, target, response} ->
        receive_result(
          pid,
          id,
          deadline,
          %{transient | response: {attempt, target, response}},
          subscription,
          monitor,
          scope
        )

      {:aikido_proxy_error, ^id, attempt, target, cause} ->
        receive_result(
          pid,
          id,
          deadline,
          Map.put(transient, :failure, {attempt, target, cause}),
          subscription,
          monitor,
          scope
        )

      {:aikido_proxy_stream, ^id, response} ->
        {:ok, response}

      {:aikido_subscription, ^subscription, %{result: {:ok, {:proxy_success, attempt, target}}}} ->
        receive_result(
          pid,
          id,
          deadline,
          %{transient | accepted: {attempt, target}},
          subscription,
          monitor,
          scope
        )

      {:aikido_subscription, ^subscription, %{result: {:error, %RequestFailed{} = error}}} ->
        cause =
          case Map.get(transient, :failure) do
            {attempt, target, cause}
            when attempt == error.attempt and target == error.target_id ->
              cause

            _ ->
              nil
          end

        {:error, %{error | cause: cause}}

      {:aikido_subscription, ^subscription, %{result: result}} ->
        result

      {:DOWN, ^monitor, :process, _, _} ->
        {:error, RequestFailed.exception(request_id: id, result: :failed)}
    after
      max(0, deadline - System.system_time(:millisecond)) ->
        cancel =
          Signal.new!("ai.proxy.cancel", %{now: System.system_time(:millisecond)})
          |> Signal.put_ctx(Map.new(scope))

        AgentServer.cast(pid, cancel)
        {:error, RequestFailed.exception(request_id: id, result: :expired)}
    end
  end

  defp scope_options(%{context: context} = scope) when not is_struct(scope),
    do: Ash.Scope.to_opts(scope, context: context)

  defp scope_options(scope), do: Ash.Scope.to_opts(scope)

  defp command(action, arguments, scope) do
    RequestAgent |> Ash.ActionInput.for_action(action, arguments, scope) |> Ash.run_action(scope)
  end
end
