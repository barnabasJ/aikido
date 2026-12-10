defmodule Aikido.AI.Proxy.StreamSwitch do
  @moduledoc false
  alias Aikido.AI.Proxy.{Provenance, StreamSession}
  alias Aikido.AI.Proxy.Errors.RequestFailed
  require Logger

  def new(session, id, deadline) do
    Stream.resource(
      fn ->
        %{
          session: session,
          id: id,
          deadline: deadline,
          source: nil,
          continuation: nil,
          committed?: false,
          observed?: false,
          completed?: false
        }
      end,
      &next/1,
      &finish/1
    )
  end

  defp next(%{source: nil} = state) do
    state |> request({:source, nil}) |> continue(state)
  end

  defp next(state) do
    if remaining(state) == 0,
      do: fail(state, RequestFailed.exception(request_id: state.id, result: :expired))

    case pull(state) do
      {:suspended, chunk, continuation} ->
        state = %{state | continuation: continuation}

        if failed_chunk?(chunk) do
          reject(state, chunk.metadata[:error] || chunk)
        else
          expose(state, chunk)
        end

      {:error, cause} ->
        reject(state, cause)

      {:done, _} ->
        complete(state)

      {:halted, _} ->
        complete(state)
    end
  end

  defp pull(state) do
    Aikido.AI.Proxy.Tracing.with_context(state.source.trace_context, fn ->
      case state.continuation do
        nil ->
          Enumerable.reduce(state.source.response.stream, {:cont, nil}, fn chunk, _ ->
            {:suspend, chunk}
          end)

        continuation ->
          continuation.({:cont, nil})
      end
    end)
  rescue
    error -> {:error, error}
  catch
    kind, reason -> {:error, {kind, reason}}
  end

  defp expose(state, chunk) do
    Aikido.AI.Proxy.Tracing.with_context(state.source.trace_context, fn ->
      if !state.observed?, do: send(state.session, {:proxy_stream_observed, state.source.key})
      state = %{state | observed?: true}

      generation? =
        chunk.type == :tool_call || Aikido.AiReact.ModelStream.generation_progress?(chunk)

      state = if !state.committed? && generation?, do: commit(state), else: state

      provenance =
        Provenance.from_attempt(state.source.descriptor, nil, state.source.response.model)

      {[%{chunk | metadata: Map.put(chunk.metadata, :aikido_proxy, provenance)}], state}
    end)
  end

  defp complete(state) do
    state |> request({:complete, state.source.key, state.observed?}) |> continue(state)
  end

  defp reject(state, cause) do
    state |> request({:reject, state.source.key, cause, state.observed?}) |> continue(state)
  end

  defp continue({:ok, source}, state) do
    if state.committed?,
      do: fail(state, RequestFailed.exception(request_id: state.id, result: :partial_output))

    next(%{state | source: source, continuation: nil, observed?: false})
  end

  defp continue(:done, state), do: {:halt, %{state | completed?: true}}
  defp continue({:error, error}, state), do: fail(state, error)

  defp request(state, request),
    do: StreamSession.call(state.session, request, state.id, state.deadline)

  defp commit(state) do
    source = state.source
    d = source.descriptor

    signal =
      Aikido.Signal.new!("ai.proxy.commit", %{
        request_id: d.request_id,
        attempt: d.attempt,
        target_id: d.target_id,
        now: System.system_time(:millisecond)
      })
      |> Aikido.Signal.put_ctx(source.scope)

    result =
      Aikido.AgentServer.call(
        source.request_pid,
        signal,
        fn runtime ->
          request = runtime.agent.state.state.request

          {:ok,
           request.status == :attempting && request.committed? && request.pending == source.key}
        end,
        timeout: max(1, remaining(state))
      )

    if result == {:ok, true},
      do: %{state | committed?: true},
      else: fail(state, RequestFailed.exception(request_id: state.id, result: :expired))
  end

  defp finish(state) do
    if state.continuation do
      try do
        Aikido.AI.Proxy.Tracing.with_context(state.source.trace_context, fn ->
          state.continuation.({:halt, nil})
        end)
      rescue
        error ->
          Logger.debug(
            "Proxy stream halt failed: #{Exception.format(:error, error, __STACKTRACE__)}"
          )
      catch
        kind, reason -> Logger.debug("Proxy stream halt exited: #{inspect({kind, reason})}")
      end
    end

    unless state.completed?, do: StreamSession.close(state.session)
    :ok
  end

  defp failed_chunk?(%{metadata: metadata}),
    do: !!metadata[:error] || metadata[:finish_reason] == :error

  defp fail(state, %RequestFailed{} = error) do
    raise if(state.committed?, do: %{error | result: :partial_output}, else: error)
  end

  defp fail(state, cause),
    do: fail(state, RequestFailed.exception(request_id: state.id, result: :failed, cause: cause))

  defp remaining(state), do: max(0, state.deadline - System.system_time(:millisecond))
end
