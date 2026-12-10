defmodule Aikido.AI.Proxy.RequestLifecycle do
  @moduledoc false

  @doc "Stop an owned request through its native lifecycle action."
  def stop(pid, scope) do
    options = if is_map(scope), do: Map.to_list(scope), else: scope

    Aikido.AI.Proxy.RequestAgent
    |> Ash.ActionInput.for_action(:stop, %{agent: pid}, options)
    |> Ash.run_action(options)
  catch
    :exit, _ -> :ok
  end
end
