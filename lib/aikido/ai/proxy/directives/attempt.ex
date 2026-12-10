defmodule Aikido.AI.Proxy.Directives.Attempt do
  @moduledoc "Launch exactly one owned provider attempt; results re-enter as typed signals."
  use Aikido.Directive
  require Ash.Tracer

  typed_struct do
    field :config, Aikido.AI.Proxy.Config do
      description "Pinned reference-only configuration."
      allow_nil? false
    end

    field :request_id, :string do
      description "Logical request identity."
      allow_nil? false
    end

    field :attempt, :integer do
      description "Reservation ordinal."
      allow_nil? false
    end

    field :target_id, :atom do
      description "Selected configured target."
      allow_nil? false
    end

    field :initial_target_id, :atom do
      description "Transient first selected target identity used to distinguish a retry from fallback."
    end

    field :deadline_at, :integer do
      description "Original request cutoff."
      allow_nil? false
    end

    field :reserved_at, :integer do
      description "Boundary time when the action adopted this reservation."
    end

    field :correlation, :map do
      description "Non-secret owning run and turn identifiers."
      default %{}
      allow_nil? false
    end

    field :owner, :term do
      description "Transient API caller PID."
      allow_nil? false
    end

    field :mode, Aikido.AI.Proxy.Types.Mode do
      description "Native buffered or streaming operation."
      default :buffered
    end
  end

  @impl true
  def exec(directive, signal, runtime) do
    pid = self()
    supervisor = Aikido.task_supervisor_name(runtime.aikido)
    tracers = Aikido.Signal.tracers(signal, runtime.aikido)
    scope = Map.put(Aikido.Signal.ctx(signal), :tracer, tracers)
    transfer = Ash.ProcessHelpers.get_context_for_transfer(tracer: scope[:tracer])

    case Task.Supervisor.start_child(supervisor, fn ->
           Ash.ProcessHelpers.transfer_context(transfer)

           Ash.Tracer.span {:custom, :aikido_proxy_attempt}, "aikido_proxy_attempt", tracers do
             Ash.Tracer.set_metadata(tracers, {:custom, :aikido_proxy_attempt}, %{
               request_id: directive.request_id,
               attempt: directive.attempt,
               target_id: directive.target_id
             })

             Aikido.AI.Proxy.Attempt.run(directive, pid, supervisor, scope)
           end
         end) do
      {:ok, _} ->
        :ok

      {:error, _} ->
        Aikido.AI.Proxy.Attempt.report(directive, pid, scope, :resolver_failed, false, nil, nil)
    end

    :ok
  end
end
