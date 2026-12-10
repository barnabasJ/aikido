defmodule AikidoTest.SelectorFailure.Signals.Bump do
  use Aikido.Signal

  signal do
    type "selector.bump"

    schema do
      attribute :payload, :string do
        description "Synthetic input available to an execution-aware selector."
      end
    end
  end
end

defmodule AikidoTest.SelectorFailure.Bump do
  use Ash.Resource.Actions.Implementation

  @impl true
  def run(input, _opts, _context),
    do: Aikido.Types.ActionResult.new(changes: %{count: input.arguments.state.count + 1})
end

defmodule AikidoTest.SelectorFailure.Agent do
  use Aikido.Agent

  agent do
    name "selector_failure"

    schema do
      attribute :count, :integer do
        description "Committed updates observed after a failing selector."
        default 0
      end

      attribute :synthetic_value, :string do
        description "Synthetic fixture data retained in native failure diagnostics."
      end
    end

    route AikidoTest.SelectorFailure.Signals.Bump, AikidoTest.SelectorFailure.Bump
  end
end

defmodule AikidoTest.SelectorFailure.Callback do
  @canary "SYNTHETIC-SELECTOR-CANARY-3197"

  def raise_with_state(state), do: :erlang.error({:synthetic_failure, @canary}, [state])

  def raise_with_event(state, event),
    do: :erlang.error({:synthetic_failure, @canary}, [state, event])

  def throw_value(_state), do: throw({:synthetic_failure, @canary})
  def exit_value(_state), do: exit({:synthetic_failure, @canary})
end

defmodule AikidoTest.SelectorFailureTest do
  use AikidoTest.Case, async: false

  alias Aikido.{AgentServer, Inspector}
  alias Aikido.Selector.Failure
  alias AikidoTest.SelectorFailure.{Agent, Callback}

  @canary "SYNTHETIC-SELECTOR-CANARY-3197"

  defp start(context),
    do: start_server(context, Agent, initial_state: %{synthetic_value: @canary})

  defp bump, do: signal("selector.bump", %{payload: @canary})

  test "native exceptions, reasons and full stack traces survive containment" do
    exception = RuntimeError.exception(@canary)
    stack = [{Callback, :raise_with_state, [%{nested: @canary}], [file: @canary, line: 7]}]
    assert {:error, {:selector_raised, ^exception, ^stack}} = Failure.raised(exception, stack)

    assert {:error, {:selector_failed, :throw, @canary, ^stack}} =
             Failure.failed(:throw, @canary, stack)
  end

  test "call, state and subscriptions retain causes while the agent continues", context do
    pid = start(context)

    for result <- [
          AgentServer.state(pid, &Callback.raise_with_state/1),
          AgentServer.call(pid, bump(), &Callback.raise_with_state/1)
        ] do
      assert {:error, {:selector_raised, %ErlangError{}, stack}} = result
      assert stack != []
      assert inspect(result, limit: :infinity) =~ @canary
    end

    for {callback, kind} <- [{&Callback.throw_value/1, :throw}, {&Callback.exit_value/1, :exit}] do
      {:ok, ref} = AgentServer.subscribe(pid, "selector.bump", callback, once: true)

      assert {:error, {:selector_failed, ^kind, {:synthetic_failure, @canary}, _}} =
               AgentServer.state(pid, callback)

      assert {:ok, :processed} = AgentServer.call(pid, bump(), fn _ -> {:ok, :processed} end)

      assert_receive {:aikido_subscription, ^ref,
                      %{
                        result:
                          {:error, {:selector_failed, ^kind, {:synthetic_failure, @canary}, _}}
                      }}
    end

    assert {:ok, 3} = AgentServer.state(pid, &{:ok, &1.agent.state.state.count})
    assert Process.alive?(pid)
  end

  test "inspector delivers the original projection exception", context do
    pid = start(context)

    {:ok, ref} =
      Inspector.attach(
        pid,
        fn runtime, event ->
          if event.signal.type == "selector.bump",
            do: Callback.raise_with_state(runtime),
            else: :skip
        end,
        flush_interval_ms: 1
      )

    try do
      assert {:ok, :processed} = AgentServer.call(pid, bump(), fn _ -> {:ok, :processed} end)
      assert_receive {:aikido_inspection, ^ref, %{entries: [entry]}}, 2_000
      assert {:error, {:selector_raised, %ErlangError{}, _}} = entry.result
      assert inspect(entry.result, limit: :infinity) =~ @canary
    after
      Inspector.detach(ref)
    end

    assert Process.alive?(pid)
  end

  test "successful values, explicit errors and skip remain selector-owned", context do
    pid = start(context)
    assert {:ok, @canary} = AgentServer.state(pid, fn _ -> {:ok, @canary} end)
    assert {:error, :chosen_error} = AgentServer.state(pid, fn _ -> {:error, :chosen_error} end)

    {:ok, skipped} = AgentServer.subscribe(pid, "selector.bump", fn _ -> :skip end)

    {:ok, explicit} =
      AgentServer.subscribe(pid, "selector.bump", fn _ -> {:error, :chosen_error} end, once: true)

    assert {:error, :chosen_error} =
             AgentServer.call(pid, bump(), fn _ -> {:error, :chosen_error} end)

    assert_receive {:aikido_subscription, ^explicit, %{result: {:error, :chosen_error}}}
    refute_receive {:aikido_subscription, ^skipped, _}
    assert :ok = AgentServer.unsubscribe(pid, skipped)
  end
end
