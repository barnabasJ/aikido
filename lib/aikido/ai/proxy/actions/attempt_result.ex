defmodule Aikido.AI.Proxy.Actions.AttemptResult do
  @moduledoc "Accept one matching outcome and reserve safe fallback through the pure core."
  use Ash.Resource.Actions.Implementation
  alias Aikido.AI.Proxy.{RequestEffects, Routing}

  @impl true
  def run(input, _, _) do
    state = input.arguments.state
    data = input.arguments

    with {:ok, request, effects} <-
           Routing.transition(state.config, state.request, data.outcome, data.now) do
      next = %{state | request: request}

      Aikido.Types.ActionResult.new(
        changes: %{request: request},
        directives: RequestEffects.directives(effects, next)
      )
    end
  end
end
