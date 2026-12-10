defmodule Aikido.AI.Proxy.TracedStream do
  @moduledoc false
  defstruct [:stream, trace_context: %{}]

  @doc "Enumerate and resume under request ancestry, restoring the consumer context after each reduction."
  def reduce(stream, accumulator, reducer) do
    reduce_with_context(
      fn -> Enumerable.reduce(stream.stream, accumulator, reducer) end,
      stream.trace_context
    )
  end

  defp reduce_with_context(work, transfer) do
    case Aikido.AI.Proxy.Tracing.with_context(transfer, work) do
      {:suspended, accumulator, continuation} ->
        {:suspended, accumulator,
         fn command ->
           reduce_with_context(fn -> continuation.(command) end, transfer)
         end}

      result ->
        result
    end
  end
end

defimpl Enumerable, for: Aikido.AI.Proxy.TracedStream do
  def reduce(stream, accumulator, reducer),
    do: Aikido.AI.Proxy.TracedStream.reduce(stream, accumulator, reducer)

  def member?(_, _), do: {:error, __MODULE__}
  def count(_), do: {:error, __MODULE__}
  def slice(_), do: {:error, __MODULE__}
end
