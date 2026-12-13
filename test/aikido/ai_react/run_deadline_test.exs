defmodule Aikido.RunDeadlineTest.Agent do
  @moduledoc false
  use Aikido.Agent

  agent do
    name "run_deadline"
    persistence :permanent
    slice :ai, Aikido.AiReact.Slice
    slice :todos, Aikido.Todo.Slice
  end
end

defmodule Aikido.RunDeadlineTest.Client do
  @moduledoc false
  @behaviour Aikido.AiReact.Client

  @impl Aikido.AiReact.Client
  @spec generate_text(model :: term(), messages :: list(), options :: keyword()) :: term()
  def generate_text(_model, _messages, options) do
    send(options[:observer], {:deadline_model, self()})

    receive do
      {:answer, response} -> response
    after
      5_000 -> {:error, :fixture_timeout}
    end
  end

  @impl Aikido.AiReact.Client
  @spec stream_text(model :: term(), messages :: list(), options :: keyword()) :: term()
  def stream_text(_model, messages, options) do
    observer = options[:observer]

    {:ok, metadata} =
      ReqLLM.StreamResponse.MetadataHandle.start_link(fn -> %{finish_reason: :stop} end)

    stream =
      Stream.map([ReqLLM.StreamChunk.text("answer")], fn chunk ->
        send(observer, {:deadline_model, self()})

        receive do
          :finish -> chunk
        end
      end)

    {:ok,
     %ReqLLM.StreamResponse{
       stream: stream,
       metadata_handle: metadata,
       cancel: fn ->
         send(observer, :deadline_stream_closed)
         :ok
       end,
       model: %LLMDB.Model{provider: :openai, id: "gpt-4o-mini"},
       context: ReqLLM.Context.new(messages)
     }}
  end
end

defmodule Aikido.RunDeadlineTest do
  use ExUnit.Case, async: true
  import AikidoTest.Case, only: [start_server: 3, unique_id: 1]
  import AikidoTest.AgentWait

  alias Aikido.AiReact.Errors.{ModelTimeout, ProviderRequestFailed, RunDeadlineExceeded}
  alias Aikido.AttemptTimingTest.Manual
  alias Aikido.AI.Test.ResponseFixtures, as: Responses

  @moduletag :tmp_dir

  setup context do
    clock = start_supervised!({Manual, self()})
    instance = Aikido.RunDeadlineTest.Instance

    durable = [
      data_dir: Path.join(context.tmp_dir, "durable"),
      scope_adapter: AikidoTest.DurableScopeAuthority,
      durable_options: [discovery_interval_ms: 100, initial_discovery_delay_ms: 0]
    ]

    durable =
      if context[:real_timer], do: durable, else: Keyword.put(durable, :timing, {Manual, clock})

    runtime = start_supervised!({Aikido, name: instance, durable: durable})

    context = %{
      aikido: instance,
      clock: clock,
      runtime: runtime,
      real_timer: context[:real_timer]
    }

    id = unique_id("deadline")
    owner = start_server(context, Aikido.RunDeadlineTest.Agent, id: id)
    Map.merge(context, %{owner: owner, id: id})
  end

  @tag story: "US-AIKIDO-DEADLINE-01"
  test "a waiting run expires without an in-flight attempt and publishes one terminal outcome",
       ctx do
    request = wait_for_todo(ctx, cutoff(ctx, 100))
    terminal = subscribe_terminal(ctx.owner)
    Manual.advance(ctx.clock, 100)
    assert_receive {:aikido_subscription, ^terminal, %{result: {:ok, failed}}}, 5_000
    assert %RunDeadlineExceeded{deadline_at: deadline, status: :waiting} = failed.error
    assert deadline == cutoff(ctx, 0)
    assert failed.request_id == request
    assert failed.prepared_tools == nil
    send_deadline(ctx.owner, request, deadline, deadline)
    send_deadline(ctx.owner, request, deadline, deadline)
    assert read_ai(ctx.owner).error == failed.error
    refute_received {:aikido_subscription, ^terminal, _}
    refute_received {:deadline_model, _}
  end

  test "nil stays unbounded and starts no run timer", ctx do
    request = wait_for_todo(ctx, nil)
    refute_received {:armed, _, {:scheduled_signal, %Aikido.Signal{type: "ai.react.deadline"}}, _}
    Manual.advance(ctx.clock, 100_000)
    assert %{status: :waiting, request_id: ^request, deadline_at: nil} = read_ai(ctx.owner)
    assert :ok = Aikido.AI.cancel(ctx.owner, request)
  end

  test "an early timer fire rechecks wall time without moving the persisted cutoff", ctx do
    deadline = cutoff(ctx, 100)
    wait_for_todo(ctx, deadline)
    owner = ctx.owner

    assert_receive {:armed, ^owner,
                    tag = {:scheduled_signal, %Aikido.Signal{type: "ai.react.deadline"}}, 100},
                   5_000

    assert 1 = Manual.fire(ctx.clock, tag)

    assert_receive {:armed, ^owner,
                    {:scheduled_signal,
                     %Aikido.Signal{type: "ai.react.deadline", data: %{deadline_at: ^deadline}}},
                    100},
                   5_000

    assert %{status: :waiting, deadline_at: ^deadline} = read_ai(owner)
    Manual.advance(ctx.clock, 99)
    assert read_ai(owner).status == :waiting
    Manual.advance(ctx.clock, 100)
    assert %RunDeadlineExceeded{deadline_at: ^deadline} = await_failed(owner).error
  end

  test "wall-clock rollback rearms only the remainder of the original instant", ctx do
    deadline = cutoff(ctx, 100)
    wait_for_todo(ctx, deadline)
    owner = ctx.owner

    assert_receive {:armed, ^owner,
                    {:scheduled_signal, %Aikido.Signal{type: "ai.react.deadline"}}, 100},
                   5_000

    assert :ok = Manual.shift_system(ctx.clock, -50)
    Manual.advance(ctx.clock, 100)

    assert_receive {:armed, ^owner,
                    {:scheduled_signal,
                     %Aikido.Signal{type: "ai.react.deadline", data: %{deadline_at: ^deadline}}},
                    150},
                   5_000

    assert %{status: :waiting, deadline_at: ^deadline} = read_ai(owner)
    Manual.advance(ctx.clock, 149)
    assert read_ai(owner).status == :waiting
    Manual.advance(ctx.clock, 150)
    assert %RunDeadlineExceeded{deadline_at: ^deadline} = await_failed(owner).error
  end

  test "a run_started hook cannot postpone arming or setup expiry", ctx do
    deadline = cutoff(ctx, 100)
    {:ok, request} = ask(ctx, deadline, hooks: [terminal_gate(:run_started)])
    assert_receive {:hook_waiting, :run_started, hook}, 5_000
    owner = ctx.owner

    assert_receive {:armed, ^owner,
                    {:scheduled_signal, %Aikido.Signal{type: "ai.react.deadline"}}, 100},
                   5_000

    Manual.advance(ctx.clock, 100)

    assert %{request_id: ^request, error: %RunDeadlineExceeded{status: :setup}} =
             await_failed(owner)

    send(hook, :release)
    assert read_ai(owner).status == :failed
    refute_received {:deadline_model, _}
  end

  test "already-expired input settles before a model request", ctx do
    deadline = cutoff(ctx, -1)
    {:ok, request} = ask(ctx, deadline)

    assert %{request_id: ^request, error: %RunDeadlineExceeded{deadline_at: ^deadline}} =
             await_failed(ctx.owner)

    refute_received {:deadline_model, _}
  end

  test "run expiry cancels real streaming work before its terminal hook completes", ctx do
    deadline = cutoff(ctx, 100)

    {:ok, request} =
      ask(ctx, deadline, options: %{streaming: true}, hooks: [terminal_gate(:run_failed)])

    assert_receive {:deadline_model, model}, 5_000
    monitor = Process.monitor(model)
    owner = ctx.owner

    assert_receive {:armed, ^owner,
                    tag = {:scheduled_signal, %Aikido.Signal{type: "ai.react.deadline"}}, 100},
                   5_000

    terminal = subscribe_terminal(owner)
    Manual.advance_without_delivery(ctx.clock, 100)
    assert 1 = Manual.fire(ctx.clock, tag)
    assert_receive {:hook_waiting, :run_failed, hook}, 5_000
    assert_receive {:DOWN, ^monitor, :process, ^model, _}, 5_000
    assert_receive :deadline_stream_closed, 5_000
    pending = read_ai(owner)
    assert pending.hook_terminal == :failed
    assert %RunDeadlineExceeded{} = pending.error
    send_deadline(owner, request, deadline, deadline)
    assert read_ai(owner).hook_sequence == pending.hook_sequence
    refute_received {:hook_waiting, :run_failed, _}
    refute_received {:aikido_subscription, ^terminal, _}
    send(hook, :release)
    assert_receive {:aikido_subscription, ^terminal, %{result: {:ok, failed}}}, 5_000
    assert %RunDeadlineExceeded{} = failed.error
    send_deadline(owner, request, deadline, deadline)
    assert read_ai(owner).error == failed.error
    refute_received {:hook_waiting, :run_failed, _}
    refute_received {:aikido_subscription, ^terminal, _}
  end

  test "run expiry stops an actual native tool attempt", ctx do
    # Tool execution budgets read the runtime clock, so this logical cutoff
    # must stay beyond the real time spent before the tool starts.
    deadline = cutoff(ctx, 60_000)
    {:ok, _request} = ask(ctx, deadline, tools: [:test_wait])
    assert_receive {:deadline_model, model}, 5_000
    send(model, {:answer, {:ok, Responses.tool_call_response([{"test_wait", %{}}])}})
    assert_receive {:tool_running, tool}, 5_000
    down = Process.monitor(tool)
    owner = ctx.owner

    assert_receive {:armed, ^owner,
                    tag = {:scheduled_signal, %Aikido.Signal{type: "ai.react.deadline"}}, 60_000},
                   5_000

    Manual.advance_without_delivery(ctx.clock, 60_000)
    assert 1 = Manual.fire(ctx.clock, tag)
    assert %RunDeadlineExceeded{} = await_failed(owner).error
    assert_receive {:DOWN, ^down, :process, ^tool, _}, 5_000
    refute_received {:deadline_model, _}
  end

  test "the competing attempt timer can win without being relabelled as whole-run expiry", ctx do
    deadline = cutoff(ctx, 100)
    {:ok, request} = ask(ctx, deadline)
    assert_receive {:deadline_model, model}, 5_000
    monitor = Process.monitor(model)
    owner = ctx.owner

    assert_receive {:armed, ^owner,
                    run_tag = {:scheduled_signal, %Aikido.Signal{type: "ai.react.deadline"}},
                    100},
                   5_000

    {attempt_owner, attempt_tag} = live_attempt_timer(ctx.clock)
    refute attempt_owner == owner
    Manual.advance_without_delivery(ctx.clock, 100)
    assert 1 = Manual.fire(ctx.clock, attempt_tag)
    failed = await_failed(owner)

    assert %ProviderRequestFailed{timeout_phase: :deadline, cause: %ModelTimeout{kind: :deadline}} =
             failed.error

    assert_receive {:DOWN, ^monitor, :process, ^model, _}, 5_000
    assert 1 = Manual.fire(ctx.clock, run_tag)
    send_deadline(owner, request, deadline, deadline)
    assert read_ai(owner).error == failed.error
  end

  test "stale request and stale deadline cannot fail or arm work for a replacement run", ctx do
    deadline = cutoff(ctx, 100)
    old_request = wait_for_todo(ctx, deadline)
    send_deadline(ctx.owner, "different-request", deadline, deadline)
    send_deadline(ctx.owner, old_request, deadline + 1, deadline + 1)

    assert %{status: :waiting, request_id: ^old_request, deadline_at: ^deadline} =
             read_ai(ctx.owner)

    assert :ok = Aikido.AI.cancel(ctx.owner, old_request)
    {:ok, request} = ask(ctx, nil)
    assert_receive {:deadline_model, model}, 5_000
    send_deadline(ctx.owner, old_request, deadline, deadline)
    send_deadline(ctx.owner, request, deadline, deadline)
    assert %{status: :running, request_id: ^request, deadline_at: nil} = read_ai(ctx.owner)
    Manual.advance(ctx.clock, 100)
    assert read_ai(ctx.owner).status == :running
    send(model, {:answer, {:ok, Responses.final_answer_response("done")}})
    assert :ok = Aikido.AI.cancel(ctx.owner, request)
  end

  test "a timer for a completed run cannot change its terminal result", ctx do
    deadline = cutoff(ctx, 100)
    {:ok, request} = ask(ctx, deadline)
    assert_receive {:deadline_model, model}, 5_000
    send(model, {:answer, {:ok, Responses.final_answer_response("completed before cutoff")}})

    completed =
      await_state_value(
        ctx.owner,
        fn runtime ->
          if runtime.agent.state.ai.status == :completed, do: runtime.agent.state.ai
        end,
        timeout: 5_000
      )

    Manual.advance(ctx.clock, 100)
    send_deadline(ctx.owner, request, deadline, deadline)

    assert %{status: :completed, result: "completed before cutoff", error: nil} =
             read_ai(ctx.owner)

    assert read_ai(ctx.owner).request_id == completed.request_id
  end

  test "saved waiting state restores as interrupted and never rearms its old timer", ctx do
    deadline = cutoff(ctx, 100)
    request = wait_for_todo(ctx, deadline)
    owner = ctx.owner

    assert_receive {:armed, ^owner,
                    {:scheduled_signal, %Aikido.Signal{type: "ai.react.deadline"}}, 100},
                   5_000

    down = Process.monitor(owner)
    supervisor = Aikido.durable_supervisor_name(ctx.aikido)
    assert :ok = Aikido.Durable.stop(supervisor, owner)
    assert_receive {:DOWN, ^down, :process, ^owner, _}, 5_000
    restored = start_server(ctx, Aikido.RunDeadlineTest.Agent, id: ctx.id)
    assert %{status: :failed, error: :interrupted, deadline_at: ^deadline} = read_ai(restored)
    send_deadline(restored, request, deadline, deadline)
    assert read_ai(restored).error == :interrupted

    refute_received {:armed, ^restored,
                     {:scheduled_signal, %Aikido.Signal{type: "ai.react.deadline"}}, _}
  end

  @tag :real_timer
  test "the production timer expires a waiting run with no attempt clock running", ctx do
    deadline = System.system_time(:millisecond) + 1_000
    wait_for_todo(ctx, deadline)
    failed = await_failed(ctx.owner)
    assert System.system_time(:millisecond) >= deadline
    assert %RunDeadlineExceeded{deadline_at: ^deadline, status: :waiting} = failed.error
  end

  defp live_attempt_timer(clock) do
    receive do
      {:armed, owner, tag = {_, _, :aikido_attempt_timeout}, 100} ->
        if Enum.any?(Manual.pending(clock), fn {_ref, {_target, message, _deadline}} ->
             message == tag
           end),
           do: {owner, tag},
           else: live_attempt_timer(clock)
    after
      5_000 -> flunk("No live model attempt timer was registered.")
    end
  end

  defp cutoff(ctx, delta), do: Manual.system_ms(ctx.clock) + delta

  defp ask(ctx, deadline, overrides \\ []) do
    timing = if ctx.real_timer, do: %{}, else: %{aikido_attempt_timing: {Manual, ctx.clock}}

    options =
      Map.merge(%{model_max_retries: 0, model_timeout_ms: 10_000}, overrides[:options] || %{})

    Aikido.AI.ask(ctx.owner, "work",
      tools: overrides[:tools] || [],
      model: "offline",
      client: Aikido.RunDeadlineTest.Client,
      llm_opts: [observer: self()],
      context: Map.put(timing, :observer, self()),
      metadata: if(is_integer(deadline), do: %{aikido_deadline_at: deadline}, else: %{}),
      options: options,
      hooks: overrides[:hooks] || []
    )
  end

  defp wait_for_todo(ctx, deadline) do
    signal = Aikido.Todo.Signals.TodoAdd.new!(%{id: "work", text: "required evidence"})
    assert {:ok, :added} = Aikido.AgentServer.call(ctx.owner, signal, fn _ -> {:ok, :added} end)
    {:ok, request} = ask(ctx, deadline, options: %{completion: :todos, todo_continuation: :wait})
    assert_receive {:deadline_model, model}, 5_000
    send(model, {:answer, {:ok, Responses.final_answer_response("proposed")}})

    assert :waiting =
             await_state_value(
               ctx.owner,
               fn runtime ->
                 if runtime.agent.state.ai.status == :waiting, do: :waiting
               end,
               timeout: 5_000
             )

    request
  end

  defp terminal_gate(event) do
    %{
      name: to_string(event),
      event: event,
      script: ~s|assert(interactions.terminal_gate({input = {event = event.type}})); return nil|,
      lua_options: [otp_app: :aikido, labels: [:hook_interactions]]
    }
  end

  defp send_deadline(owner, request, deadline, observed) do
    signal =
      Aikido.AiReact.Signals.Deadline.new!(%{
        request_id: request,
        deadline_at: deadline,
        observed_at: observed
      })

    assert :ok = Aikido.AgentServer.cast(owner, signal)
  end

  defp subscribe_terminal(owner) do
    {:ok, reference} =
      Aikido.AgentServer.subscribe(
        owner,
        "ai.react.**",
        fn runtime ->
          ai = runtime.agent.state.ai
          if ai.status in [:completed, :failed], do: {:ok, ai}, else: :skip
        end,
        once: true
      )

    reference
  end

  defp await_failed(owner) do
    await_state_value(
      owner,
      fn runtime ->
        if runtime.agent.state.ai.status == :failed, do: runtime.agent.state.ai
      end,
      timeout: 5_000
    )
  end

  defp read_ai(owner) do
    assert {:ok, ai} = Aikido.AgentServer.state(owner, &{:ok, &1.agent.state.ai})
    ai
  end
end
