defmodule Aikido.AI.Proxy.Actions.Advance do
  @moduledoc "Adopt the next reservation after a matching capacity wake."
  use Ash.Resource.Actions.Implementation
  alias Aikido.AI.Proxy.{RequestEffects, Routing}

  @impl true
  def run(input, _, _) do
    state = input.arguments.state

    if input.arguments.request_id == state.request.request_id do
      with {:ok, request, effects} <-
             Routing.transition(state.config, state.request, :advance, input.arguments.now) do
        Aikido.Types.ActionResult.new(
          changes: %{request: request},
          directives: RequestEffects.directives(effects, %{state | request: request})
        )
      end
    else
      Aikido.Types.ActionResult.new(changes: %{})
    end
  end
end
