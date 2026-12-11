defmodule Aikido.AI.Proxy.Weighted do
  @moduledoc "Pure weighted ticket selection and configured-target preference."

  @doc "Select the owner of an explicit zero-based ticket; zero weights own no tickets."
  def choose([], _ticket), do: :none

  def choose([{id, weight} | _], ticket)
      when is_integer(weight) and weight > 0 and is_integer(ticket) and ticket >= 0 and
             ticket < weight,
      do: {:ok, id}

  def choose([{_, weight} | rest], ticket)
      when is_integer(weight) and weight >= 0 and is_integer(ticket) and ticket >= weight,
      do: choose(rest, ticket - weight)

  def choose(_, _), do: :none

  @doc "Move a configured identity first while retaining the other fallback identities in order."
  def prefer(ids, id) do
    if Enum.member?(ids, id), do: [id | Enum.reject(ids, &(&1 == id))], else: ids
  end
end
