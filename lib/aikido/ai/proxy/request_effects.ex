defmodule Aikido.AI.Proxy.RequestEffects do
  @moduledoc false

  @doc "Convert pure effects into native descriptors; no I/O occurs here."
  def directives(effects, state) do
    Enum.flat_map(effects, fn
      {:attempt, id, attempt, target, deadline} ->
        [
          %Aikido.AI.Proxy.Directives.Attempt{
            config: state.config,
            request_id: id,
            attempt: attempt,
            target_id: target,
            deadline_at: deadline,
            reserved_at: state.request.reserved_at,
            correlation: state.request.correlation,
            owner: state.owner,
            mode: state.mode
          }
        ]

      {:wait, id, cutoff} ->
        [
          %Aikido.AI.Proxy.Directives.Wait{
            request_id: id,
            until: cutoff,
            deadline_at: state.request.deadline_at,
            owner: state.owner
          }
        ]

      {:finish, _} ->
        []
    end)
  end
end
