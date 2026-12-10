defmodule Aikido.AI.Proxy.RequestAgent do
  @moduledoc "Internal temporary request host; restored requests never replay external work."
  use Aikido.Agent
  @behaviour Aikido.Durable.Codec

  agent do
    name "proxy_request"
    persistence :temporary

    schema do
      attribute :config, Aikido.AI.Proxy.Config do
        description "Validated pinned configuration containing credential references only."
        public? true
      end

      attribute :request, Aikido.AI.Proxy.RequestState do
        description "Pure request decisions; adopted before dispatch."
        public? true
      end

      attribute :owner, :term do
        description "Transient caller PID; removed from every checkpoint."
      end

      attribute :mode, Aikido.AI.Proxy.Types.Mode do
        description "Transient buffered or native stream operation."
        default :buffered
      end
    end

    route Aikido.AI.Proxy.Signals.Advance, Aikido.AI.Proxy.Actions.Advance, public?: false
    route Aikido.AI.Proxy.Signals.Begin, Aikido.AI.Proxy.Actions.Begin, public?: false

    route Aikido.AI.Proxy.Signals.AttemptResult, Aikido.AI.Proxy.Actions.AttemptResult,
      public?: false

    route Aikido.AI.Proxy.Signals.Cancel, Aikido.AI.Proxy.Actions.Cancel, public?: false
    route Aikido.AI.Proxy.Signals.Commit, Aikido.AI.Proxy.Actions.Commit, public?: false
  end

  @impl true
  def externalize(state),
    do: state |> Map.drop([:messages, :options, :response]) |> Map.put(:owner, nil)

  @impl true
  def reinstate(state) do
    request = state[:request]

    request =
      if request && request.status != :terminal,
        do: %{
          request
          | status: :terminal,
            pending: nil,
            result: :failed,
            unknown_dispatches:
              request.unknown_dispatches + if(is_nil(request.pending), do: 0, else: 1)
        },
        else: request

    state |> externalize() |> Map.put(:request, request)
  end

  @impl true
  def reinstate(state, %{fresh?: true}), do: state
  def reinstate(state, %{fresh?: false}), do: reinstate(state)
end
