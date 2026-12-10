defmodule Aikido.AI.Proxy.Actions.Cancel do
  @moduledoc "Settle cancellation through the request transition."
  use Ash.Resource.Actions.Implementation

  @impl true
  def run(input, _, _) do
    state = input.arguments.state

    with {:ok, request, _} <-
           Aikido.AI.Proxy.Routing.transition(
             state.config,
             state.request,
             :cancel,
             input.arguments.now
           ) do
      Aikido.Types.ActionResult.new(changes: %{request: request})
    end
  end
end
