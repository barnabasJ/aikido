defmodule Aikido.AI.Proxy.Directives.Wait do
  @moduledoc "Schedule one bounded capacity wait; actual wake time re-enters through a signal."
  use Aikido.Directive
  require Ash.Tracer

  typed_struct do
    field :request_id, :string do
      description "Logical request owning this wait."
      allow_nil? false
    end

    field :until, :integer do
      description "Observed absolute wake cutoff, already bounded by the request deadline."
      allow_nil? false
    end

    field :deadline_at, :integer do
      description "Original request deadline bounding this wait."
      allow_nil? false
    end

    field :owner, :term do
      description "Transient caller owning cancellation."
      allow_nil? false
    end
  end

  @impl true
  def exec(d, signal, runtime) do
    request = self()
    tracers = Aikido.Signal.tracers(signal, runtime.aikido)
    scope = Map.put(Aikido.Signal.ctx(signal), :tracer, tracers)
    transfer = Ash.ProcessHelpers.get_context_for_transfer(tracer: tracers)

    case Task.Supervisor.start_child(Aikido.task_supervisor_name(runtime.aikido), fn ->
           Ash.ProcessHelpers.transfer_context(transfer)

           Ash.Tracer.span {:custom, :aikido_proxy_wait}, "aikido_proxy_wait", tracers do
             wait(d, request, scope)
           end
         end) do
      {:ok, _} ->
        :ok

      {:error, _} ->
        cancelled =
          Aikido.AI.Proxy.Signals.Cancel.new!(%{now: System.system_time(:millisecond)})
          |> Aikido.Signal.put_ctx(scope)

        Aikido.AgentServer.cast(request, cancelled)
    end

    :ok
  end

  defp wait(d, request, scope) do
    owner_ref = Process.monitor(d.owner)
    request_ref = Process.monitor(request)

    try do
      receive do
        {:DOWN, ^owner_ref, :process, _, _} ->
          Aikido.AI.Proxy.RequestLifecycle.stop(request, scope)

        {:DOWN, ^request_ref, :process, _, _} ->
          :ok
      after
        Aikido.AI.Proxy.Routing.wait_delay(
          d.until,
          System.system_time(:millisecond),
          d.deadline_at
        ) ->
          signal =
            Aikido.AI.Proxy.Signals.Advance.new!(%{
              request_id: d.request_id,
              now: System.system_time(:millisecond)
            })
            |> Aikido.Signal.put_ctx(scope)

          Aikido.AgentServer.cast(request, signal)
      end
    after
      Process.demonitor(owner_ref, [:flush])
      Process.demonitor(request_ref, [:flush])
    end
  end
end
