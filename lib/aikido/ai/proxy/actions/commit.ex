defmodule Aikido.AI.Proxy.Actions.Commit do
  @moduledoc "Adopt commitment before exposing a matching generation chunk."
  use Ash.Resource.Actions.Implementation

  @impl true
  def run(input, _, _) do
    state = input.arguments.state
    data = input.arguments
    event = {:commit, data.request_id, data.attempt, data.target_id}

    with {:ok, request, _} <-
           Aikido.AI.Proxy.Routing.transition(state.config, state.request, event, data.now) do
      Aikido.Types.ActionResult.new(changes: %{request: request})
    end
  end
end
