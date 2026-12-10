defmodule Aikido.AI.Proxy.Actions.Begin do
  @moduledoc "Adopt initial request context and reserve its first attempt."
  use Ash.Resource.Actions.Implementation
  alias Aikido.AI.Proxy.{RequestEffects, Routing}

  @impl true
  def run(input, _, _) do
    state = input.arguments.state
    data = input.arguments

    if state.request.status == :ready && state.request.reservations == 0 do
      with {:ok, config} <- Aikido.AI.Proxy.Config.validate(state.config),
           {:ok, request, effects} <-
             Routing.transition(config, state.request, :advance, data.now) do
        state = %{
          state
          | request: request,
            owner: data.owner,
            mode: data.mode
        }

        Aikido.Types.ActionResult.new(
          changes: Map.take(state, [:request, :owner, :mode]),
          directives: RequestEffects.directives(effects, state)
        )
      end
    else
      Aikido.Types.ActionResult.new(changes: %{})
    end
  end
end
