defmodule Aikido.AI.Proxy.StreamSession do
  @moduledoc "Owns transient stream inputs and native sources while actions retain every routing decision."
  alias Aikido.AI.Proxy.{Attempt, Failure, Provenance, RequestInput, RequestLifecycle}
  alias Aikido.AI.Proxy.Errors.RequestFailed
  alias ReqLLM.StreamResponse.MetadataHandle
  alias Aikido.{AgentServer, Signal}
  require Logger

  def open(pid, id, deadline, messages, generation, controls, scope) do
    caller = self()
    reply = make_ref()
    supervisor = Aikido.task_supervisor_name(controls[:instance])
    transfer = Ash.ProcessHelpers.get_context_for_transfer(tracer: scope[:tracer])

    case Task.Supervisor.start_child(supervisor, fn ->
           Ash.ProcessHelpers.transfer_context(transfer)

           run(
             pid,
             id,
             deadline,
             messages,
             generation,
             controls,
             scope,
             {caller, reply, supervisor}
           )
         end) do
      {:ok, session} ->
        monitor = Process.monitor(session)

        try do
          receive do
            {^reply, result} -> result
            {:DOWN, ^monitor, :process, _, reason} -> {:error, error(id, deadline, reason)}
          after
            remaining(deadline) ->
              close(session)
              {:error, error(id, deadline, :timeout)}
          end
        after
          Process.demonitor(monitor, [:flush])
        end

      {:error, reason} ->
        {:error, error(id, deadline, reason)}
    end
  end

  def call(session, request, id, deadline) do
    reference = make_ref()
    monitor = Process.monitor(session)
    send(session, {:proxy_stream_call, self(), reference, request})

    try do
      receive do
        {^reference, result} -> result
        {:DOWN, ^monitor, :process, _, reason} -> {:error, error(id, deadline, reason)}
      after
        remaining(deadline) -> {:error, error(id, deadline, :timeout)}
      end
    after
      Process.demonitor(monitor, [:flush])
    end
  end

  def close(session) do
    send(session, :proxy_stream_close)
    :ok
  end

  defp run(pid, id, deadline, messages, generation, controls, scope, {caller, reply, supervisor}) do
    owner_ref = Process.monitor(caller)
    request_ref = Process.monitor(pid)

    selector = fn runtime ->
      request = runtime.agent.state.state.request
      if request.status == :terminal, do: {:ok, request}, else: :skip
    end

    with {:ok, subscription} <-
           AgentServer.subscribe(pid, "ai.proxy.**", selector,
             once: true,
             timeout: max(1, remaining(deadline))
           ) do
      state = %{
        pid: pid,
        id: id,
        deadline: deadline,
        scope: scope,
        caller: caller,
        reply: reply,
        supervisor: supervisor,
        owner_ref: owner_ref,
        request_ref: request_ref,
        subscription: subscription,
        input: RequestInput.new(messages, generation, controls[:inline_credentials]),
        current: nil,
        retired: %{},
        relays: %{},
        observations: %{},
        terminal: nil,
        reader: nil,
        metadata_waiters: [],
        metadata: nil,
        handle: nil,
        handle_ref: nil,
        ready?: false,
        terminal_notified?: false
      }

      begin =
        Signal.new!("ai.proxy.begin", %{
          owner: self(),
          mode: :stream,
          now: System.system_time(:millisecond)
        })

      AgentServer.cast(pid, Signal.put_ctx(begin, Map.new(scope)))

      try do
        loop(state)
      after
        safely(fn -> AgentServer.unsubscribe(pid, subscription) end)
        RequestLifecycle.stop(pid, scope)
        Process.demonitor(owner_ref, [:flush])
        Process.demonitor(request_ref, [:flush])
      end
    else
      failure -> send(caller, {reply, failure})
    end
  end

  defp loop(%{ready?: false, terminal_notified?: true} = state), do: cleanup(state)

  defp loop(state) do
    id = state.id
    subscription = state.subscription

    receive do
      {:aikido_proxy_input, ^id, key, worker, target} ->
        loop(%{state | input: RequestInput.reply(state.input, key, worker, target)})

      {:aikido_proxy_stream_source, ^id, guardian, descriptor, response, scope, transfer} ->
        key = {descriptor.attempt, descriptor.target_id}

        source = %{
          key: key,
          descriptor: descriptor,
          response: response,
          scope: scope,
          request_pid: state.pid,
          trace_context: transfer,
          guardian: guardian,
          metadata: nil,
          observed?: false
        }

        task =
          Task.Supervisor.async_nolink(state.supervisor, fn ->
            Ash.ProcessHelpers.transfer_context(transfer)
            {key, fetch_metadata(response, state.deadline)}
          end)

        state = %{state | current: source, relays: Map.put(state.relays, task.ref, {task, key})}
        state = if state.ready?, do: state, else: announce_stream(state, response, transfer)
        loop(deliver_source(state))

      {reference, {key, metadata}} when is_reference(reference) ->
        if Map.has_key?(state.relays, reference) do
          Process.demonitor(reference, [:flush])
          state = %{state | relays: Map.delete(state.relays, reference)}
          loop(receive_metadata(state, key, metadata))
        else
          loop(state)
        end

      {:aikido_proxy_attempt_finished, ^id, attempt, target, response} ->
        loop(
          finish_terminal(%{
            state
            | observations: Map.put(state.observations, {attempt, target}, response)
          })
        )

      {:aikido_proxy_error, ^id, _attempt, _target, _cause} ->
        loop(state)

      {:aikido_subscription, ^subscription, %{result: {:ok, request}}} ->
        loop(finish_terminal(%{state | terminal: request}))

      {:proxy_stream_call, from, reference, :metadata} ->
        loop(
          deliver_metadata(%{
            state
            | metadata_waiters: [{from, reference} | state.metadata_waiters]
          })
        )

      {:proxy_stream_call, from, reference, {:source, previous}} ->
        loop(deliver_source(%{state | reader: {from, reference, :source, previous, nil}}))

      {:proxy_stream_call, from, reference, {:reject, key, cause, observed}} ->
        state = %{state | reader: {from, reference, :reject, key, {cause, observed}}}
        loop(resolve_reader(state))

      {:proxy_stream_call, from, reference, {:complete, key, observed}} ->
        loop(
          resolve_reader(%{state | reader: {from, reference, :complete, key, {nil, observed}}})
        )

      {:proxy_stream_observed, key} ->
        current =
          if state.current && state.current.key == key,
            do: %{state.current | observed?: true},
            else: state.current

        loop(%{state | current: current})

      {:DOWN, reference, :process, _pid, reason} ->
        cond do
          reference in [state.owner_ref, state.handle_ref] ->
            cleanup(state)

          reference == state.request_ref && is_nil(state.terminal) ->
            state |> fail_waiters(error(id, state.deadline, {:request_down, reason})) |> cleanup()

          Map.has_key?(state.relays, reference) ->
            {_task, key} = state.relays[reference]
            state = %{state | relays: Map.delete(state.relays, reference)}
            loop(receive_metadata(state, key, %{error: {:metadata_task_exit, reason}}))

          true ->
            loop(state)
        end

      :proxy_stream_close ->
        cleanup(state)
    after
      remaining(state.deadline) ->
        state |> fail_waiters(error(id, state.deadline, :timeout)) |> cleanup()
    end
  rescue
    error ->
      cleanup(state)
      reraise error, __STACKTRACE__
  catch
    kind, reason ->
      cleanup(state)
      :erlang.raise(kind, reason, __STACKTRACE__)
  end

  defp announce_stream(state, response, transfer) do
    session = self()

    {:ok, handle} =
      MetadataHandle.start_link(fn ->
        Ash.ProcessHelpers.transfer_context(transfer)

        case call(session, :metadata, state.id, state.deadline) do
          {:ok, metadata} -> metadata
          {:error, reason} -> %{error: reason}
        end
      end)

    Process.unlink(handle)

    stream = %{
      response
      | stream: %Aikido.AI.Proxy.TracedStream{
          stream: Aikido.AI.Proxy.StreamSwitch.new(session, state.id, state.deadline),
          trace_context: transfer
        },
        metadata_handle: handle,
        cancel: fn -> close(session) end
    }

    send(state.caller, {state.reply, {:ok, stream}})
    %{state | handle: handle, handle_ref: Process.monitor(handle), ready?: true}
  end

  defp fetch_metadata(response, deadline) do
    MetadataHandle.await(response.metadata_handle, max(1, remaining(deadline)))
  rescue
    reason -> %{error: reason}
  catch
    kind, reason -> %{error: {kind, reason}}
  end

  defp receive_metadata(%{current: %{key: key} = source} = state, key, metadata) do
    source = %{source | metadata: metadata}
    state = %{state | current: source}
    cause = metadata[:error] || if(metadata[:finish_reason] == :error, do: metadata)

    if cause do
      {kind, _cutoff} = Failure.stream_evidence(metadata, System.system_time(:millisecond))

      kind =
        Failure.classify_stream(kind, metadata[:response_activity?] != false || source.observed?)

      if Failure.replay?(kind) do
        reject_source(state, cause, false)
      else
        state |> cache_metadata(metadata) |> resolve_reader()
      end
    else
      state |> cache_metadata(metadata) |> resolve_reader()
    end
  end

  defp receive_metadata(state, _retired_key, _metadata), do: state

  defp cache_metadata(state, metadata) do
    source = state.current

    provenance =
      Provenance.from_attempt(source.descriptor, metadata[:response_model], source.response.model)

    metadata =
      metadata
      |> Map.put(:response_source, Map.take(source.response, [:model, :context]))
      |> Map.update(
        :provider_meta,
        %{aikido_proxy: provenance},
        &Map.put(&1 || %{}, :aikido_proxy, provenance)
      )

    deliver_metadata(%{state | metadata: metadata})
  end

  defp deliver_metadata(%{metadata: nil} = state), do: state

  defp deliver_metadata(state) do
    Enum.each(state.metadata_waiters, fn {from, reference} ->
      send(from, {reference, {:ok, state.metadata}})
    end)

    %{state | metadata_waiters: []}
  end

  defp resolve_reader(%{reader: nil} = state), do: state

  defp resolve_reader(%{terminal: request} = state) when not is_nil(request),
    do: finish_terminal(state)

  defp resolve_reader(%{reader: {_, _, _, key, _}} = state) do
    cond do
      Map.has_key?(state.retired, key) -> deliver_source(state)
      is_nil(state.current) || state.current.key != key -> deliver_source(state)
      is_nil(state.current.metadata) -> state
      true -> resolve_current_reader(state)
    end
  end

  defp resolve_current_reader(%{reader: {_, _, operation, _, {cause, observed}}} = state) do
    metadata = state.current.metadata
    cause = cause || metadata[:error] || if(metadata[:finish_reason] == :error, do: metadata)

    if operation == :complete && is_nil(cause) do
      Aikido.AI.Proxy.Tracing.with_context(state.current.trace_context, fn ->
        Attempt.report(
          state.current.descriptor,
          state.pid,
          state.current.scope,
          :success,
          true,
          nil,
          nil,
          metadata[:usage]
        )
      end)

      state
    else
      reject_source(state, cause, observed)
    end
  end

  defp reject_source(state, cause, observed) do
    source = state.current
    metadata = source.metadata
    now = System.system_time(:millisecond)
    {kind, cutoff} = Failure.stream_evidence(Map.put(metadata, :error, cause), now)
    activity = metadata[:response_activity?] != false || source.observed? || observed
    kind = Failure.classify_stream(kind, activity)
    dispatched = if is_integer(metadata[:status]) || activity, do: true, else: nil
    close_source(source)

    Aikido.AI.Proxy.Tracing.with_context(source.trace_context, fn ->
      Attempt.report(
        source.descriptor,
        state.pid,
        source.scope,
        kind,
        dispatched,
        {:error, cause},
        cutoff,
        metadata[:usage]
      )
    end)

    %{
      state
      | current: nil,
        retired: Map.put(state.retired, source.key, true),
        metadata: nil,
        observations: Map.put(state.observations, source.key, {:error, cause})
    }
  end

  defp deliver_source(%{reader: nil} = state), do: state

  defp deliver_source(%{terminal: request} = state) when not is_nil(request),
    do: finish_terminal(state)

  defp deliver_source(%{current: nil} = state), do: state

  defp deliver_source(%{reader: {from, reference, _, previous, _}} = state) do
    if state.current.key != previous do
      send(from, {reference, {:ok, state.current}})
      %{state | reader: nil}
    else
      state
    end
  end

  defp finish_terminal(%{terminal: nil} = state), do: state

  defp finish_terminal(state) do
    request = state.terminal
    outcome = request.last_outcome
    key = if outcome, do: {outcome.attempt, outcome.target_id}

    if outcome && !Map.has_key?(state.observations, key) do
      state
    else
      result =
        if request.result == :success, do: :done, else: {:error, terminal_error(state, key)}

      if state.reader do
        {from, reference, _, _, _} = state.reader
        send(from, {reference, result})
      end

      if !state.ready?, do: send(state.caller, {state.reply, result})
      state = %{state | reader: nil, terminal_notified?: true}

      state =
        if request.result == :success, do: state, else: fail_metadata(state, elem(result, 1))

      state
    end
  end

  defp terminal_error(state, key) do
    request = state.terminal
    outcome = request.last_outcome

    cause =
      case state.observations[key] do
        {:error, cause} -> cause
        _ -> nil
      end

    RequestFailed.exception(
      request_id: state.id,
      result:
        if(request.committed? && request.result != :cancelled,
          do: :partial_output,
          else: request.result
        ),
      attempt: outcome && outcome.attempt,
      target_id: outcome && outcome.target_id,
      failure_kind: outcome && outcome.kind,
      cause: cause
    )
  end

  defp fail_waiters(state, reason) do
    if state.reader do
      {from, reference, _, _, _} = state.reader
      send(from, {reference, {:error, reason}})
    end

    if !state.ready?, do: send(state.caller, {state.reply, {:error, reason}})
    fail_metadata(%{state | reader: nil}, reason)
  end

  defp fail_metadata(state, reason), do: deliver_metadata(%{state | metadata: %{error: reason}})

  defp cleanup(state) do
    if state.current, do: close_source(state.current)

    Enum.each(state.relays, fn {_reference, {task, _key}} -> Task.shutdown(task, :brutal_kill) end)

    if state.handle, do: safely(fn -> MetadataHandle.stop(state.handle) end)
    :ok
  end

  defp close_source(source) do
    safely(fn -> ReqLLM.StreamResponse.close(source.response) end)
    send(source.guardian, {:proxy_stream_release, source.descriptor.request_id})
    :ok
  end

  defp safely(work) do
    work.()
  rescue
    error ->
      Logger.debug(
        "Proxy stream cleanup failed: #{Exception.format(:error, error, __STACKTRACE__)}"
      )
  catch
    kind, reason -> Logger.debug("Proxy stream cleanup exited: #{inspect({kind, reason})}")
  end

  defp error(id, deadline, cause),
    do:
      RequestFailed.exception(
        request_id: id,
        result: if(remaining(deadline) == 0, do: :expired, else: :failed),
        cause: cause
      )

  defp remaining(deadline), do: max(0, deadline - System.system_time(:millisecond))
end
