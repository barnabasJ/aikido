defmodule AgentExamples.HandoffTest do
  use ExUnit.Case, async: true
  @moduletag capture_log: true

  alias AgentExamples.Playground
  alias AgentExamples.AI.ScriptedClient

  # ConversationAssistant: context_max_tokens 4_000 minus handoff_buffer_tokens 1_000.
  @threshold 3_000
  @slug "conversation"

  test "conversation history built over streamed turns reaches a streamed handoff and continues" do
    owner = Ash.UUIDv7.generate()
    assert {:ok, %{record: %{pid: pid}}} = Playground.start(owner, @slug, %{})
    on_exit(fn -> Playground.stop(owner, @slug) end)

    # Seed earlier history just below the threshold, then grow it through turns.
    seed(owner, pid, 2_850)
    assert estimated_tokens(pid) in 2_700..2_950

    ask(owner, "Remember this")
    first = ai(pid)
    assert first.handoff_count == 0
    assert first.estimated_tokens < @threshold
    assert first.result =~ "I remember"

    # Size the next prompt from the cached estimate so only accumulated history,
    # not this one message, carries the conversation over the threshold.
    growth = @threshold - first.estimated_tokens + 20
    assert growth < 200
    prompt = "Continue with " <> String.duplicate("x", growth * 3)
    ask(owner, prompt)

    after_handoff = ai(pid)
    assert after_handoff.handoff_count == 1
    assert after_handoff.handoff_pending == nil

    texts = Enum.map(after_handoff.context.messages, &text/1)
    assert Enum.any?(texts, &(&1 =~ ScriptedClient.handoff_document()))
    refute Enum.any?(texts, &(&1 =~ "I remember" and &1 =~ "about to be replaced"))
    refute Enum.any?(texts, &(&1 =~ "Seeded history"))
    assert after_handoff.result =~ "Latest: #{prompt}"
    assert after_handoff.estimated_tokens < @threshold
  end

  defp seed(owner, pid, target) do
    install(owner, String.duplicate("x", 3_000))
    filler = 3_000 + (target - estimated_tokens(pid)) * 3
    install(owner, String.duplicate("x", filler))
  end

  defp install(owner, filler) do
    messages = [
      ReqLLM.Context.user("Seeded history " <> filler),
      ReqLLM.Context.assistant("Noted.")
    ]

    assert :ok = Playground.command(owner, @slug, :replace_context, %{messages: messages})
  end

  defp ask(owner, query) do
    Playground.subscribe(owner)
    assert :ok = Playground.command(owner, @slug, :ask, %{query: query})
    await(owner, &(&1.status in [:completed, :failed]), 30_000)
    assert %{status: :completed} = Playground.get(owner, @slug)
  end

  defp await(owner, predicate, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout
    wait(owner, predicate, deadline)
  end

  defp wait(owner, predicate, deadline) do
    run = Playground.get(owner, @slug)

    if predicate.(run) do
      :ok
    else
      remaining = max(deadline - System.monotonic_time(:millisecond), 0)

      receive do
        {:run_updated, ^owner, @slug} -> wait(owner, predicate, deadline)
      after
        remaining -> flunk("Timed out waiting for #{@slug}: #{inspect(run.status)}")
      end
    end
  end

  defp estimated_tokens(pid), do: ai(pid).estimated_tokens

  defp ai(pid) do
    {:ok, ai} = Aikido.AgentServer.state(pid, &{:ok, &1.agent.state.ai})
    ai
  end

  defp text(message), do: Enum.map_join(message.content, &(&1.text || ""))
end
