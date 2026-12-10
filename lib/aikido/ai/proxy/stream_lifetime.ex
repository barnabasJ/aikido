defmodule Aikido.AI.Proxy.StreamLifetime do
  @moduledoc "Retains one native stream producer until release, terminal state or owner death."
  require Logger

  def run(response, d, pid, scope, subscription, owner_ref, request_ref) do
    transfer = Ash.ProcessHelpers.get_context_for_transfer(tracer: scope[:tracer])

    send(
      d.owner,
      {:aikido_proxy_stream_source, d.request_id, self(), d, response, scope, transfer}
    )

    try do
      id = d.request_id

      receive do
        {:proxy_stream_release, ^id} -> :ok
        {:aikido_subscription, ^subscription, _} -> :ok
        {:DOWN, ^owner_ref, :process, _, _} -> Aikido.AI.Proxy.RequestLifecycle.stop(pid, scope)
        {:DOWN, ^request_ref, :process, _, _} -> :ok
      after
        max(0, d.deadline_at - System.system_time(:millisecond)) -> :ok
      end
    after
      close(response)
    end
  end

  defp close(response) do
    ReqLLM.StreamResponse.close(response)
  rescue
    error ->
      Logger.debug(
        "Proxy source cleanup failed: #{Exception.format(:error, error, __STACKTRACE__)}"
      )
  catch
    kind, reason -> Logger.debug("Proxy source cleanup exited: #{inspect({kind, reason})}")
  end
end
