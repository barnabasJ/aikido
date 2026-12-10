defmodule Aikido.AI.Proxy.RequestInput do
  @moduledoc false

  def new(messages, generation, inline),
    do: %{messages: messages, generation: generation, inline: inline, initial_target_id: nil}

  def reply(input, key, worker, target) do
    first = if is_nil(input.initial_target_id), do: target, else: input.initial_target_id

    answer =
      case Map.fetch(input.inline, target) do
        {:ok, authentication} -> {:inline, authentication}
        :error -> :resolve
      end

    send(worker, {key, {answer, input.messages, input.generation, first}})
    %{input | initial_target_id: first}
  end
end
