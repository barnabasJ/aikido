defmodule Aikido.AiReact.Actions.Deadline do
  @moduledoc "Checks a matching live run or settles its observed whole-run expiry once."
  use Ash.Resource.Actions.Implementation

  alias Aikido.AiReact.{HookQueue, RunState}
  alias Aikido.AiReact.Directives.CheckRunDeadline
  alias Aikido.AiReact.Errors.RunDeadlineExceeded

  @impl Ash.Resource.Actions.Implementation
  @spec run(input :: Ash.ActionInput.t(), options :: keyword(), context :: map()) :: term()
  def run(input, _options, _context) do
    with {:ok, state, directives} <- check_matching_run(input) do
      changes =
        if state == input.arguments.state,
          do: %{},
          else: Map.take(state, Enum.map(Ash.Resource.Info.attributes(input.resource), & &1.name))

      Aikido.Types.ActionResult.new(changes: changes, directives: directives)
    end
  end

  defp check_matching_run(input) do
    state = input.arguments.state
    data = input.arguments

    cond do
      state.status not in [:setup, :running, :waiting] ||
          not is_nil(state.hook_terminal) || state.request_id != data.request_id ||
          state.deadline_at != data.deadline_at ->
        {:ok, state, []}

      is_integer(data.observed_at) && data.observed_at >= data.deadline_at ->
        error = %RunDeadlineExceeded{deadline_at: data.deadline_at, status: state.status}
        failed = %{state | status: :failed, error: error, hooks_pending: %{}}

        {:ok, failed, []}
        |> RunState.resolve_run_outcome(input)
        |> HookQueue.queue_event_hooks_if_changed(input, :run_failed, %{reason: error})

      true ->
        {:ok, state,
         [%CheckRunDeadline{request_id: data.request_id, deadline_at: data.deadline_at}]}
    end
  end
end
