defmodule Aikido.AI.Proxy.Tracing do
  @moduledoc false

  @doc "Run a deferred consumer or observer under native Ash trace ancestry, then restore its previous context."
  def with_context(transfer, work) do
    previous = Ash.ProcessHelpers.get_context_for_transfer(tracer: Map.keys(transfer))

    try do
      Ash.ProcessHelpers.transfer_context(transfer)
      work.()
    after
      Ash.ProcessHelpers.transfer_context(previous)
    end
  end
end
