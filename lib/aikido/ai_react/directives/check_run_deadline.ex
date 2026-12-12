defmodule Aikido.AiReact.Directives.CheckRunDeadline do
  @moduledoc "Checks wall time outside reducers and schedules or reports the same run cutoff."
  use Aikido.Directive

  alias Aikido.AiReact.AttemptTiming

  typed_struct do
    field :request_id, :string do
      description "Run identifier carried through checks and observed expiry."
      allow_nil? false
    end

    field :deadline_at, :integer do
      description "Immutable caller cutoff in Unix milliseconds."
      allow_nil? false
    end
  end

  @impl Aikido.Directive
  @spec exec(directive :: struct(), input_signal :: Aikido.Signal.t(), runtime :: map()) :: :ok
  def exec(directive, input_signal, runtime) do
    timing =
      case get_in(Aikido.Signal.ctx(input_signal), [:context, :aikido_attempt_timing]) do
        nil -> Aikido.Durable.timing(Map.get(runtime, :durable_server))
        capability -> AttemptTiming.resolve(capability)
      end

    observed_at = AttemptTiming.system_ms(timing)
    remaining = directive.deadline_at - observed_at

    signal = %Aikido.Signal{
      type: "ai.react.deadline",
      data: %{
        request_id: directive.request_id,
        deadline_at: directive.deadline_at,
        observed_at: if(remaining <= 0, do: observed_at)
      }
    }

    if remaining <= 0 do
      Aikido.Directives.Emit.exec(%Aikido.Directives.Emit{signal: signal}, input_signal, runtime)
    else
      signal =
        signal
        |> Aikido.Directive.materialize_signal()
        |> Aikido.Signal.inherit(input_signal)

      AttemptTiming.schedule_at(
        timing,
        self(),
        {:scheduled_signal, signal},
        AttemptTiming.monotonic_ms(timing) + remaining
      )

      :ok
    end
  end
end
