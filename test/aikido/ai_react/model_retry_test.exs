defmodule Aikido.ModelRetryTest.HoldTools do
  use Ash.Resource.Actions.Implementation

  @impl true
  def run(input, _options, context) do
    send(context.actor.observer, {:tools_preparing, self()})

    receive do
      :release -> {:ok, input.arguments.options}
    end
  end
end

defmodule Aikido.ModelRetryTest.PrepareProvider do
  use Ash.Resource.Actions.Implementation

  @impl true
  def run(input, _options, context) do
    if context.actor.native_http do
      model =
        ReqLLM.model!(%{
          provider: :openai,
          id: "native-status",
          extra: %{"wire" => %{"protocol" => "openai_chat"}}
        })

      Aikido.AiReact.Types.ModelRequest.new(
        model: model,
        options:
          input.arguments.options
          |> Keyword.put(:api_key, "synthetic-test-only")
          |> Keyword.put(:req_http_options, adapter: Aikido.ModelRetryTest.NativeAdapter)
      )
    else
      Aikido.AiReact.Types.ModelRequest.new(
        model: input.arguments.model,
        options: Keyword.put(input.arguments.options, :observer, context.actor.observer)
      )
    end
  end
end

defmodule Aikido.ModelRetryTest.JournalFailure do
  use Ash.Resource.Actions.Implementation

  @impl true
  def run(input, _options, _context) do
    {:context_handoff_failed, reason} = input.context.aikido.agent.state.ai.error

    payload =
      Map.put(
        Aikido.AiReact.ModelAttemptObservation.failure(reason),
        :kind,
        :context_handoff_failed
      )

    thread = input.arguments.state

    with {:ok, updated} <-
           Aikido.Thread.Journal.append(
             thread,
             %{kind: :error, payload: payload},
             input.context.aikido.signal
           ) do
      Aikido.Types.ActionResult.new(changes: Aikido.Thread.Journal.changes(thread, updated))
    end
  end
end

defmodule Aikido.ModelRetryTest.Agent do
  use Aikido.Agent

  agent do
    name "model_retry"
    persistence :permanent
    slice :ai, Aikido.AiReact.Slice
    slice :thread, Aikido.Thread.Slice

    route Aikido.AiReact.Signals.HandoffFailed, Aikido.ModelRetryTest.JournalFailure,
      mount: :thread,
      priority: -20,
      public?: false
  end

  actions do
    action :hold_tools, {:array, :tuple} do
      constraints items: [fields: [key: [type: :atom], value: [type: :term]]]

      argument :options, {:array, :tuple},
        allow_nil?: false,
        constraints: [items: [fields: [key: [type: :atom], value: [type: :term]]]]

      argument :metadata, :map, default: %{}
      run Aikido.ModelRetryTest.HoldTools
    end

    action :prepare_provider, Aikido.AiReact.Types.ModelRequest do
      argument :model, :term, allow_nil?: false

      argument :options, {:array, :tuple},
        allow_nil?: false,
        constraints: [items: [fields: [key: [type: :atom], value: [type: :term]]]]

      run Aikido.ModelRetryTest.PrepareProvider
    end
  end
end

defmodule Aikido.ModelRetryTest.NativeAdapter do
  def run(request) do
    body = %{
      id: "native-status",
      model: "native-status",
      choices: [
        %{
          index: 0,
          message: %{role: "assistant", content: "observed native response"},
          finish_reason: "stop"
        }
      ]
    }

    {request,
     Req.Response.new(
       status: 200,
       headers: [{"content-type", "application/json"}],
       body: Jason.encode!(body)
     )}
  end
end

defmodule Aikido.ModelRetryTest.Client do
  def generate_text(_model, _messages, options) do
    send(options[:observer], {:provider_wait, self(), options})

    receive do
      {:respond, response} -> response
    end
  end

  def stream_text(_model, _messages, options) do
    observer = options[:observer]
    send(observer, {:stream_open, self(), options})
    # A test may select the terminal stream metadata, such as an in-band provider error.
    terminal = Keyword.get(options, :stream_metadata, %{finish_reason: :stop})

    {:ok, metadata} = ReqLLM.StreamResponse.MetadataHandle.start_link(fn -> terminal end)

    stream =
      Stream.resource(
        fn -> nil end,
        fn state ->
          send(observer, {:wire_wait, self()})

          receive do
            {:chunk, chunk} ->
              {[chunk], state}

            {:chunks, chunks} ->
              {chunks, state}

            :finish ->
              {:halt, state}
          end
        end,
        fn _ -> :ok end
      )

    {:ok,
     %ReqLLM.StreamResponse{
       stream: stream,
       metadata_handle: metadata,
       cancel: fn ->
         send(observer, {:stream_closed, self()})
         :ok
       end,
       model: %LLMDB.Model{provider: :openai, id: "gpt-4o-mini"},
       context: ReqLLM.Context.new()
     }}
  end
end

defmodule Aikido.ModelRetryTest do
  # Burst latency assertions and global telemetry capture need an isolated test window.
  use AikidoTest.Case, async: false
  alias Aikido.AiReact.Errors.ProviderRequestFailed
  alias Aikido.AttemptTimingTest.Manual

  setup ctx do
    clock = start_supervised!({Manual, self()})

    actor = %{
      id: unique_id("model-owner"),
      observer: self(),
      native_http: Map.get(ctx, :native_http, false)
    }

    owner = start_server(ctx, Aikido.ModelRetryTest.Agent, initialization_options: [actor: actor])
    %{clock: clock, owner: owner, actor: actor}
  end

  test "tool preparation uses the same supplied clock before the first model attempt", ctx do
    deadline = Manual.system_ms(ctx.clock) + 100

    {:ok, _} =
      ask(ctx, deadline,
        options: %{
          model_timeout_ms: 50,
          tool_preparation: {Aikido.ModelRetryTest.Agent, :hold_tools}
        }
      )

    assert_receive {:tools_preparing, worker}, 5_000
    monitor = Process.monitor(worker)
    assert_receive {:armed, _, _, 50}, 5_000
    :ok = Manual.advance(ctx.clock, 50)
    state = await_state(ctx.owner, &(&1.ai.status == :failed))
    assert state.ai.error == :timeout
    assert state.ai.model_attempts == []
    assert_receive {:DOWN, ^monitor, :process, ^worker, :killed}, 5_000
    refute_receive {:provider_wait, _, _}
  end

  test "silent nonstreaming handoff retries spend one deadline and persist a typed journal receipt",
       ctx do
    assert %{status: :processed} =
             Aikido.ModelRetryTest.Agent
             |> Ash.ActionInput.for_action(
               :replace_context,
               %{
                 agent: ctx.owner,
                 messages: [ReqLLM.Context.user(String.duplicate("evidence ", 3_000))]
               },
               actor: ctx.actor
             )
             |> Ash.run_action!()

    deadline = Manual.system_ms(ctx.clock) + 150

    {:ok, _} =
      ask(ctx, deadline, options: %{context_max_tokens: 5_000, handoff_buffer_tokens: 1_000})

    assert_receive {:provider_wait, first, first_options}, 5_000
    assert first_options[:total_deadline_at] == deadline - 50
    refute Keyword.has_key?(first_options, :total_timeout)
    first_monitor = Process.monitor(first)
    await_attempt(ctx.owner, &(&1.mode == :handoff && &1.phase == :started))
    :ok = Manual.advance(ctx.clock, 100)
    backoff = await_attempt(ctx.owner, &(&1.phase == :backoff))
    assert backoff.delay_ms == 20
    assert backoff.timeout_phase == :attempt
    assert_receive {:DOWN, ^first_monitor, :process, ^first, :killed}, 5_000

    :ok = Manual.advance(ctx.clock, 120)
    assert_receive {:provider_wait, second, second_options}, 5_000
    assert second != first
    assert second_options[:total_deadline_at] == deadline
    refute Keyword.has_key?(second_options, :total_timeout)
    expire_attempt_before_run(ctx, 150)

    state = await_state(ctx.owner, &(&1.ai.status == :failed && terminal?(&1.ai)))

    assert {:context_handoff_failed, %ProviderRequestFailed{timeout_phase: :deadline}} =
             state.ai.error

    assert state.ai.deadline_at == deadline
    refute Keyword.has_key?(state.ai.llm_opts, :observer)
    assert state.ai.handoff_pending == nil

    assert [%{kind: :error, payload: %{kind: :context_handoff_failed, timeout_phase: :deadline}}] =
             state.thread.entries

    assert Enum.all?(state.ai.model_attempts, &(&1.deadline_at == deadline))
    refute_receive {:provider_wait, _, _}

    pool = Aikido.durable_supervisor_name(ctx.aikido)
    {:ok, id} = Aikido.AgentServer.state(ctx.owner, &{:ok, &1.id})
    assert :ok = Aikido.Durable.stop(pool, ctx.owner, scope: %{actor: ctx.actor})
    restored = start_server(ctx, Aikido.ModelRetryTest.Agent, id: id)

    assert {:ok, receipt} =
             Aikido.AgentServer.state(restored, &{:ok, &1.agent.state.thread.entries})

    assert receipt == state.thread.entries
  end

  test "a streamed handoff outlasts its progress window while chunks arrive, then the run continues",
       ctx do
    install_large_history(ctx)
    deadline = Manual.system_ms(ctx.clock) + 400

    {:ok, _} =
      ask(ctx, deadline,
        options:
          streamed_handoff_options(%{
            model_timeout_ms: 300,
            progress_timeout_ms: 40,
            model_max_retries: 0
          })
      )

    assert_receive {:stream_open, writer, writer_options}, 5_000
    assert writer_options[:tools] == []
    await_attempt(ctx.owner, &(&1.mode == :handoff && Map.get(&1, :opened, false)))
    assert_receive {:wire_wait, ^writer}, 5_000
    assert_receive {:armed, caller, _, 40}, 5_000

    for {time, part} <- [{30, "Decision: "}, {60, "continue "}, {90, "with the plan."}] do
      :ok = Manual.advance(ctx.clock, time)
      send(writer, {:chunk, ReqLLM.StreamChunk.text(part)})
      assert_receive {:wire_wait, ^writer}, 5_000
      # Each chunk re-arms the progress bound from its own arrival.
      expected = time + 40
      assert_receive {:armed, ^caller, _, ^expected}, 5_000
    end

    # 90 ms of generation, more than twice the 40 ms progress window.
    send(writer, :finish)

    assert_receive {:stream_open, successor, _}, 5_000
    assert_receive {:wire_wait, ^successor}, 5_000
    send(successor, {:chunk, ReqLLM.StreamChunk.text("done")})
    assert_receive {:wire_wait, ^successor}, 5_000
    send(successor, :finish)

    state = await_state(ctx.owner, &(&1.ai.status == :completed))
    assert state.ai.handoff_count == 1
    assert state.ai.last_handoff.document == "Decision: continue with the plan."
    assert state.ai.result == "done"
    refute_receive {:provider_wait, _, _}
  end

  test "a stalled streamed handoff fails typed at its progress bound and keeps the context",
       ctx do
    install_large_history(ctx)
    {:ok, before} = Aikido.AgentServer.state(ctx.owner, &{:ok, &1.agent.state.ai})
    deadline = Manual.system_ms(ctx.clock) + 400

    {:ok, _} =
      ask(ctx, deadline,
        options:
          streamed_handoff_options(%{
            model_timeout_ms: 300,
            progress_timeout_ms: 40,
            model_max_retries: 0
          })
      )

    assert_receive {:stream_open, writer, _}, 5_000
    assert_receive {:wire_wait, ^writer}, 5_000
    await_attempt(ctx.owner, &(&1.mode == :handoff && Map.get(&1, :opened, false)))
    assert_receive {:armed, _, _, 40}, 5_000
    :ok = Manual.advance(ctx.clock, 40)
    assert_receive {:stream_closed, _}, 5_000

    state = await_state(ctx.owner, &(&1.ai.status == :failed && terminal?(&1.ai)))

    assert {:context_handoff_failed, %ProviderRequestFailed{timeout_phase: :stream_idle}} =
             state.ai.error

    assert state.ai.handoff_pending == nil
    # The original history stays in place (followed by the run's own query);
    # no takeover document replaced it.
    original = length(before.context.messages)
    assert Enum.take(state.ai.context.messages, original) == before.context.messages

    refute Enum.any?(state.ai.context.messages, fn message ->
             Enum.map_join(message.content, &(&1.text || "")) =~
               "ONLY thing your successor receives"
           end)

    assert state.ai.streaming_text == ""

    assert [
             %{
               kind: :error,
               payload: %{kind: :context_handoff_failed, timeout_phase: :stream_idle}
             }
           ] =
             state.thread.entries
  end

  test "a streamed handoff whose chunks keep arriving still ends at the run deadline", ctx do
    install_large_history(ctx)
    {:ok, before} = Aikido.AgentServer.state(ctx.owner, &{:ok, &1.agent.state.ai})
    deadline = Manual.system_ms(ctx.clock) + 100

    {:ok, _} =
      ask(ctx, deadline,
        options:
          streamed_handoff_options(%{
            model_timeout_ms: 300,
            progress_timeout_ms: 40,
            model_max_retries: 0
          })
      )

    assert_receive {:stream_open, writer, _}, 5_000
    await_attempt(ctx.owner, &(&1.mode == :handoff && Map.get(&1, :opened, false)))
    assert_receive {:wire_wait, ^writer}, 5_000

    for {time, part} <- [{30, "Decision: "}, {60, "continue "}, {90, "with the plan"}] do
      :ok = Manual.advance(ctx.clock, time)
      send(writer, {:chunk, ReqLLM.StreamChunk.text(part)})
      assert_receive {:wire_wait, ^writer}, 5_000
    end

    # Progress is current (re-armed to 130 ms), so only the absolute deadline ends it.
    expire_attempt_before_run(ctx, 100)
    assert_receive {:stream_closed, _}, 5_000
    state = await_state(ctx.owner, &(&1.ai.status == :failed && terminal?(&1.ai)))

    assert {:context_handoff_failed, %ProviderRequestFailed{timeout_phase: :deadline}} =
             state.ai.error

    assert state.ai.handoff_pending == nil
    assert_original_context(state, before)

    assert [%{kind: :error, payload: %{kind: :context_handoff_failed, timeout_phase: :deadline}}] =
             state.thread.entries
  end

  test "an in-band provider error ending a streamed handoff fails like a failed request",
       ctx do
    install_large_history(ctx)
    {:ok, before} = Aikido.AgentServer.state(ctx.owner, &{:ok, &1.agent.state.ai})
    deadline = Manual.system_ms(ctx.clock) + 400

    {:ok, _} =
      ask(ctx, deadline,
        llm_opts: [
          stream_metadata: %{finish_reason: :error, terminal?: true, error: "upstream failed"}
        ],
        options:
          streamed_handoff_options(%{
            model_timeout_ms: 300,
            progress_timeout_ms: 200,
            model_max_retries: 0,
            handoff_max_regenerations: 1
          })
      )

    assert_receive {:stream_open, writer, _}, 5_000
    assert_receive {:wire_wait, ^writer}, 5_000
    send(writer, {:chunk, ReqLLM.StreamChunk.text("Decision: ")})
    assert_receive {:wire_wait, ^writer}, 5_000
    send(writer, :finish)

    state = await_state(ctx.owner, &(&1.ai.status == :failed && terminal?(&1.ai)))
    # ReqLLM returns the stream's error reason instead of a response, so it is
    # not classified as a `:response_error` summary; an untyped reason passes through.
    assert state.ai.error == {:context_handoff_failed, "upstream failed"}
    assert state.ai.handoff_pending == nil
    assert state.ai.handoff_response == nil
    assert_original_context(state, before)
    # Provider failures are not summary defects, so the summary is not regenerated.
    refute_receive {:stream_open, _, _}
  end

  test "an empty streamed handoff document is regenerated as a stream", ctx do
    install_large_history(ctx)
    deadline = Manual.system_ms(ctx.clock) + 400

    {:ok, _} =
      ask(ctx, deadline,
        options:
          streamed_handoff_options(%{
            model_timeout_ms: 300,
            progress_timeout_ms: 200,
            handoff_max_regenerations: 1
          })
      )

    assert_receive {:stream_open, empty, _}, 5_000
    assert_receive {:wire_wait, ^empty}, 5_000
    send(empty, :finish)

    assert_receive {:stream_open, regenerated, regenerated_options}, 5_000
    assert regenerated_options[:tools] == []
    assert_receive {:wire_wait, ^regenerated}, 5_000
    send(regenerated, {:chunk, ReqLLM.StreamChunk.text("Next action: verify the plan.")})
    assert_receive {:wire_wait, ^regenerated}, 5_000
    send(regenerated, :finish)

    assert_receive {:stream_open, successor, _}, 5_000
    assert_receive {:wire_wait, ^successor}, 5_000
    send(successor, {:chunk, ReqLLM.StreamChunk.text("done")})
    assert_receive {:wire_wait, ^successor}, 5_000
    send(successor, :finish)

    state = await_state(ctx.owner, &(&1.ai.status == :completed))
    # Each generation, including the regeneration, takes its own handoff number.
    assert state.ai.handoff_count == 2
    assert state.ai.handoff_regenerations == 1
    assert state.ai.last_handoff.document == "Next action: verify the plan."
  end

  test "a truncated streamed handoff document fails typed and keeps the context", ctx do
    install_large_history(ctx)
    {:ok, before} = Aikido.AgentServer.state(ctx.owner, &{:ok, &1.agent.state.ai})
    deadline = Manual.system_ms(ctx.clock) + 400

    {:ok, _} =
      ask(ctx, deadline,
        llm_opts: [stream_metadata: %{finish_reason: :length}],
        options:
          streamed_handoff_options(%{
            model_timeout_ms: 300,
            progress_timeout_ms: 200,
            handoff_max_regenerations: 1
          })
      )

    assert_receive {:stream_open, writer, _}, 5_000
    assert_receive {:wire_wait, ^writer}, 5_000
    send(writer, {:chunk, ReqLLM.StreamChunk.text("Mission: inspect")})
    assert_receive {:wire_wait, ^writer}, 5_000
    send(writer, :finish)

    state = await_state(ctx.owner, &(&1.ai.status == :failed))
    assert state.ai.error == {:context_handoff_failed, :truncated_document}
    assert state.ai.handoff_response.finish_reason == :length
    assert_original_context(state, before)
    refute_receive {:stream_open, _, _}
  end

  test "cancelling a streamed handoff closes its stream and fails cancelled", ctx do
    install_large_history(ctx)
    deadline = Manual.system_ms(ctx.clock) + 400

    {:ok, _} =
      ask(ctx, deadline,
        options: streamed_handoff_options(%{model_timeout_ms: 300, progress_timeout_ms: 200})
      )

    assert_receive {:stream_open, writer, _}, 5_000
    assert_receive {:wire_wait, ^writer}, 5_000
    send(writer, {:chunk, ReqLLM.StreamChunk.text("Decision: ")})
    assert_receive {:wire_wait, ^writer}, 5_000

    assert :ok = Aikido.AI.cancel(ctx.owner, nil, actor: ctx.actor)
    assert_receive {:stream_closed, _}, 5_000
    state = await_state(ctx.owner, &(&1.ai.status == :failed && terminal?(&1.ai)))
    assert state.ai.error == :cancelled
    assert state.ai.handoff_pending == nil
    assert hd(state.ai.model_attempts).terminal_outcome == :cancelled
    refute_receive {:stream_open, _, _}
  end

  test "opened zero-chunk stream times out, cleans up and backs off without inventing HTTP status",
       ctx do
    deadline = Manual.system_ms(ctx.clock) + 100
    {:ok, _} = ask(ctx, deadline, options: %{streaming: true, progress_timeout_ms: 40})
    assert_receive {:stream_open, first, _options}, 5_000
    assert_receive {:wire_wait, ^first}, 5_000
    await_attempt(ctx.owner, &Map.get(&1, :opened, false))
    :ok = Manual.advance(ctx.clock, 40)
    attempt = await_attempt(ctx.owner, &(&1.phase == :backoff))
    assert attempt.opened
    assert attempt.wire_chunks == 0
    assert attempt.qualifying_chunks == 0
    refute Map.has_key?(attempt, :status)
    refute Map.has_key?(attempt, :first_chunk_at)
    assert attempt.timeout_phase == :stream_idle
    assert is_integer(attempt.cleanup_at)
    assert_receive {:stream_closed, _}, 5_000
    :ok = Manual.advance(ctx.clock, 60)
    assert_receive {:stream_open, second, options}, 5_000
    assert options[:total_deadline_at] == deadline
    assert_receive {:wire_wait, ^second}, 5_000
    expire_attempt_before_run(ctx, 100)
    state = await_state(ctx.owner, &(&1.ai.status == :failed && terminal?(&1.ai)))
    assert %ProviderRequestFailed{timeout_phase: :deadline} = state.ai.error
  end

  test "qualifying unrendered chunks cannot extend the inherited absolute deadline", ctx do
    deadline = Manual.system_ms(ctx.clock) + 100

    {:ok, _} =
      ask(ctx, deadline,
        options: %{
          streaming: true,
          model_timeout_ms: 200,
          progress_timeout_ms: 40,
          model_max_retries: 0
        }
      )

    assert_receive {:stream_open, worker, _}, 5_000
    assert_receive {:wire_wait, ^worker}, 5_000
    assert_receive {:armed, caller, _, 40}, 5_000

    for {time, count} <- [{30, 1}, {60, 2}, {90, 3}] do
      :ok = Manual.advance(ctx.clock, time)

      part = ReqLLM.Message.ContentPart.image_url("https://example.invalid/generated.png")
      send(worker, {:chunk, ReqLLM.StreamChunk.content_part(part)})

      assert_receive {:wire_wait, ^worker}, 5_000
      expected = min(time + 40, 100)
      assert_receive {:armed, ^caller, _, ^expected}, 5_000

      if count == 1 do
        attempt = await_attempt(ctx.owner, &(Map.get(&1, :qualifying_chunks) == 1))
        assert is_integer(attempt.first_progress_at)
        assert attempt.rendered_chunks == 0
      end
    end

    expire_attempt_before_run(ctx, 100)
    state = await_state(ctx.owner, &(&1.ai.status == :failed && terminal?(&1.ai)))
    assert %ProviderRequestFailed{timeout_phase: :deadline} = state.ai.error
    assert state.ai.streaming_text == ""
    assert state.ai.streaming_thinking == ""
    [attempt] = state.ai.model_attempts
    assert attempt.wire_chunks == 3
    assert attempt.qualifying_chunks == 3
    assert attempt.rendered_chunks == 0
    assert attempt.outcome == :failed
    assert is_integer(attempt.first_chunk_at)
    assert is_integer(attempt.cleanup_at)
    assert is_integer(attempt.ended_at)
    assert is_integer(attempt.delivered_at)
  end

  test "same-signature failures open a typed circuit inside the existing retry budget", ctx do
    deadline = Manual.system_ms(ctx.clock) + 300

    {:ok, _} =
      ask(ctx, deadline, options: %{provider_failure_threshold: 2, provider_backoff_ms: 50})

    assert_receive {:provider_wait, first, _}, 5_000
    error = ReqLLM.Error.API.Stream.exception(reason: "synthetic private provider text")
    send(first, {:respond, {:error, error}})
    await_attempt(ctx.owner, &(&1.phase == :backoff))
    :ok = Manual.advance(ctx.clock, 20)
    assert_receive {:provider_wait, second, _}, 5_000
    send(second, {:respond, {:error, error}})
    backoff = await_attempt(ctx.owner, &(&1.phase == :provider_backoff))
    assert backoff.delay_ms == 50
    assert backoff.cause_type == ReqLLM.Error.API.Stream
    refute Map.has_key?(backoff, :status)
    refute inspect(backoff) =~ "synthetic private provider text"
    :ok = Manual.advance(ctx.clock, 69)
    refute_receive {:provider_wait, _, _}
    :ok = Manual.advance(ctx.clock, 70)
    assert_receive {:provider_wait, third, _}, 5_000

    send(
      third,
      {:respond, {:ok, Aikido.AI.Test.ResponseFixtures.final_answer_response("recovered")}}
    )

    state = await_state(ctx.owner, &(&1.ai.status == :completed && terminal?(&1.ai)))
    assert state.ai.result == "recovered"
    assert length(state.ai.model_attempts) == 3
    assert hd(state.ai.model_attempts).outcome == :completed
  end

  test "circuit cancellation interrupts the wait, and lifecycle telemetry contains safe typed facts",
       ctx do
    handler = {__MODULE__, make_ref()}

    events =
      for phase <- [:started, :ended, :cleanup, :provider_backoff, :terminal],
          do: [:aikido, :ai, :model_attempt, phase]

    :ok = :telemetry.attach_many(handler, events, &__MODULE__.attempt_event/4, self())
    on_exit(fn -> :telemetry.detach(handler) end)

    deadline = Manual.system_ms(ctx.clock) + 300

    {:ok, _} =
      ask(ctx, deadline, options: %{provider_failure_threshold: 1, provider_backoff_ms: 250})

    assert_receive {:provider_wait, first, _}, 5_000

    send(
      first,
      {:respond,
       {:error,
        ReqLLM.Error.API.Response.exception(
          status: 429,
          response_body: %{secret: "SYNTHETIC-PRIVATE-BODY"}
        )}}
    )

    backoff = await_attempt(ctx.owner, &(&1.phase == :provider_backoff))
    assert backoff.status == 429
    assert backoff.delay_ms == 250
    assert backoff.cause_type == ReqLLM.Error.API.Response

    assert_receive {:attempt_event, [:aikido, :ai, :model_attempt, :provider_backoff],
                    %{system_time: _}, facts},
                   5_000

    assert facts.phase == :provider_backoff
    refute inspect(facts) =~ "SYNTHETIC-PRIVATE-BODY"

    assert :ok = Aikido.AI.cancel(ctx.owner, nil, actor: ctx.actor)
    state = await_state(ctx.owner, &(&1.ai.status == :failed && terminal?(&1.ai)))
    assert state.ai.error == :cancelled
    assert hd(state.ai.model_attempts).terminal_outcome == :cancelled
    :ok = Manual.advance(ctx.clock, 300)
    refute_receive {:provider_wait, _, _}
  end

  @doc false
  def attempt_event(event, measurements, metadata, observer),
    do: send(observer, {:attempt_event, event, measurements, metadata})

  test "fast wire bursts coalesce state and telemetry while timeout delivery retains exact counts",
       ctx do
    handler = {__MODULE__, make_ref()}
    phases = [:started, :wire, :cleanup, :ended, :terminal]
    events = Enum.map(phases, &[:aikido, :ai, :model_attempt, &1])
    :ok = :telemetry.attach_many(handler, events, &__MODULE__.attempt_event/4, self())
    on_exit(fn -> :telemetry.detach(handler) end)

    counts =
      for size <- [0, 12, 12_000] do
        {:ok, signals} =
          Aikido.AgentServer.subscribe(ctx.owner, "ai.react.model_attempt", fn runtime ->
            {:ok, hd(runtime.agent.state.ai.model_attempts).phase}
          end)

        {:ok, terminal} =
          Aikido.AgentServer.subscribe(
            ctx.owner,
            "ai.react.model_attempt",
            fn runtime ->
              case runtime.agent.state.ai.model_attempts do
                [%{phase: :terminal} = attempt | _] -> {:ok, attempt}
                _ -> :skip
              end
            end,
            once: true
          )

        start = Manual.monotonic_ms(ctx.clock)
        deadline = Manual.system_ms(ctx.clock) + 150

        {:ok, request_id} =
          ask(ctx, deadline,
            options: %{
              streaming: true,
              model_timeout_ms: 150,
              progress_timeout_ms: 100_000,
              stream_batch_bytes: 1_000_000,
              stream_batch_ms: 100_000,
              model_max_retries: 0
            }
          )

        assert_receive {:stream_open, worker, _}, 5_000
        assert_receive {:wire_wait, ^worker}, 5_000
        chunks = burst_chunks(size)

        if size > 0 do
          send(worker, {:chunks, Enum.take(chunks, 3)})
          assert_receive {:wire_wait, ^worker}, 5_000
          await_attempt(ctx.owner, &Map.has_key?(&1, :first_progress_at))
        end

        send(worker, {:chunks, Enum.drop(chunks, 3)})
        assert_receive {:wire_wait, ^worker}, 5_000

        # The agent remains available while the I/O controller consumes private notices.
        assert {:ok, :responsive} =
                 Aikido.AgentServer.state(ctx.owner, fn _ -> {:ok, :responsive} end,
                   timeout: 1_000
                 )

        :ok = Manual.advance(ctx.clock, start + 150)
        assert_receive {:aikido_subscription, ^terminal, %{result: {:ok, attempt}}}, 2_000

        assert_receive {:attempt_event, [:aikido, :ai, :model_attempt, :terminal], _,
                        %{request_id: ^request_id}},
                       2_000

        assert attempt.wire_chunks == size
        assert attempt.rendered_chunks == div(size, 3)
        assert attempt.qualifying_chunks == div(size, 3) * 2
        assert attempt.nonqualifying_chunks == div(size, 3)
        assert attempt.terminal_outcome == :failed

        if size == 0 do
          refute Map.has_key?(attempt, :first_chunk_at)
          refute Map.has_key?(attempt, :first_progress_at)
        else
          assert is_integer(attempt.first_chunk_at)
          assert is_integer(attempt.first_progress_at)
        end

        # A call after the terminal transition is also a barrier for subscription delivery.
        assert {:ok, _} = Aikido.AgentServer.state(ctx.owner, &{:ok, &1.agent.state.ai.status})
        Aikido.AgentServer.unsubscribe(ctx.owner, signals)
        {signal_count, telemetry_count} = drain_publications(signals, request_id, 0, 1)
        assert signal_count == telemetry_count
        assert signal_count <= 8
        {size, signal_count}
      end

    assert [{0, _}, {12, count}, {12_000, count}] = counts
  end

  test "completed rendered bursts publish their final counts without a diagnostic backlog", ctx do
    handler = {__MODULE__, make_ref()}

    events =
      Enum.map(
        [:started, :wire, :cleanup, :ended, :terminal],
        &[:aikido, :ai, :model_attempt, &1]
      )

    :ok = :telemetry.attach_many(handler, events, &__MODULE__.attempt_event/4, self())
    on_exit(fn -> :telemetry.detach(handler) end)

    counts =
      for size <- [12, 12_000] do
        {:ok, signals} =
          Aikido.AgentServer.subscribe(ctx.owner, "ai.react.model_attempt", fn runtime ->
            {:ok, hd(runtime.agent.state.ai.model_attempts).phase}
          end)

        deadline = Manual.system_ms(ctx.clock) + 150

        {:ok, request_id} =
          ask(ctx, deadline,
            options: %{
              streaming: true,
              model_timeout_ms: 150,
              progress_timeout_ms: 100_000,
              stream_batch_bytes: 1_000_000,
              stream_batch_ms: 100_000,
              model_max_retries: 0
            }
          )

        assert_receive {:stream_open, worker, _}, 5_000
        assert_receive {:wire_wait, ^worker}, 5_000
        send(worker, {:chunk, ReqLLM.StreamChunk.text("x")})
        assert_receive {:wire_wait, ^worker}, 5_000
        await_attempt(ctx.owner, &Map.has_key?(&1, :first_progress_at))
        send(worker, {:chunks, List.duplicate(ReqLLM.StreamChunk.text("x"), size - 1)})
        assert_receive {:wire_wait, ^worker}, 5_000
        send(worker, :finish)

        assert_receive {:attempt_event, [:aikido, :ai, :model_attempt, :terminal], _,
                        %{request_id: ^request_id}},
                       2_000

        state = await_state(ctx.owner, &(&1.ai.status == :completed && terminal?(&1.ai)))
        [attempt] = state.ai.model_attempts
        assert attempt.wire_chunks == size
        assert attempt.qualifying_chunks == size
        assert attempt.rendered_chunks == size
        assert attempt.nonqualifying_chunks == 0
        assert attempt.terminal_outcome == :completed
        assert byte_size(state.ai.result) == size
        Aikido.AgentServer.unsubscribe(ctx.owner, signals)
        {signal_count, telemetry_count} = drain_publications(signals, request_id, 0, 1)
        assert signal_count == telemetry_count
        assert signal_count <= 7
        signal_count
      end

    assert [count, count] = counts
  end

  @tag native_http: true
  test "native buffered completion survives restore without a status callback", ctx do
    deadline = Manual.system_ms(ctx.clock) + 10_000

    {:ok, _} =
      ask(ctx, deadline,
        client: ReqLLM.Generation,
        options: %{model_timeout_ms: 10_000, model_max_retries: 0}
      )

    state =
      await_state(
        ctx.owner,
        &(&1.ai.status in [:completed, :failed] && terminal?(&1.ai)),
        15_000
      )

    assert state.ai.status == :completed,
           "Native buffered request ended as #{inspect(state.ai.status)}: #{inspect(state.ai.error)}"

    assert state.ai.result == "observed native response"
    assert [%{absolute_deadline_at: ^deadline} = attempt] = state.ai.model_attempts
    refute Map.has_key?(attempt, :status)
    refute Keyword.has_key?(state.ai.llm_opts, :on_response_status)
    refute get_in(state.ai.llm_opts, [:req_http_options, :plugins])
    pool = Aikido.durable_supervisor_name(ctx.aikido)
    {:ok, id} = Aikido.AgentServer.state(ctx.owner, &{:ok, &1.id})
    assert :ok = Aikido.Durable.stop(pool, ctx.owner, scope: %{actor: ctx.actor})
    restored = start_server(ctx, Aikido.ModelRetryTest.Agent, id: id)
    assert {:ok, persisted} = Aikido.AgentServer.state(restored, &{:ok, &1.agent.state.ai})
    assert persisted.model_attempts == state.ai.model_attempts
    refute Keyword.has_key?(persisted.llm_opts, :on_response_status)
    refute get_in(persisted.llm_opts, [:req_http_options, :plugins])
  end

  test "an opened stream needs no status callback and cannot refresh semantic progress", ctx do
    deadline = Manual.system_ms(ctx.clock) + 100

    {:ok, _} =
      ask(ctx, deadline,
        options: %{streaming: true, progress_timeout_ms: 40, model_max_retries: 0}
      )

    assert_receive {:stream_open, worker, options}, 5_000
    refute Keyword.has_key?(options, :on_response_status)
    assert_receive {:wire_wait, ^worker}, 5_000
    await_attempt(ctx.owner, &Map.get(&1, :opened, false))
    :ok = Manual.advance(ctx.clock, 40)
    state = await_state(ctx.owner, &(&1.ai.status == :failed && terminal?(&1.ai)))
    assert [%{timeout_phase: :stream_idle} = attempt] = state.ai.model_attempts
    refute Map.has_key?(attempt, :status)
    refute Map.has_key?(attempt, :first_progress_at)
    assert attempt.wire_chunks == 0
  end

  defp burst_chunks(0), do: []

  defp burst_chunks(size) do
    part = ReqLLM.Message.ContentPart.image_url("https://example.invalid/generated.png")

    List.duplicate(
      [
        ReqLLM.StreamChunk.meta(%{}),
        ReqLLM.StreamChunk.text("x"),
        ReqLLM.StreamChunk.content_part(part)
      ],
      div(size, 3)
    )
    |> List.flatten()
  end

  defp drain_publications(reference, request_id, signals, telemetry) do
    receive do
      {:aikido_subscription, ^reference, _} ->
        drain_publications(reference, request_id, signals + 1, telemetry)

      {:attempt_event, [:aikido, :ai, :model_attempt, _], _, %{request_id: ^request_id}} ->
        drain_publications(reference, request_id, signals, telemetry + 1)
    after
      0 -> {signals, telemetry}
    end
  end

  defp install_large_history(ctx) do
    assert %{status: :processed} =
             Aikido.ModelRetryTest.Agent
             |> Ash.ActionInput.for_action(
               :replace_context,
               %{
                 agent: ctx.owner,
                 messages: [ReqLLM.Context.user(String.duplicate("evidence ", 3_000))]
               },
               actor: ctx.actor
             )
             |> Ash.run_action!()
  end

  # The original history stays in place (followed by the run's own query);
  # no takeover document replaced it.
  defp assert_original_context(state, before) do
    original = length(before.context.messages)
    assert Enum.take(state.ai.context.messages, original) == before.context.messages
  end

  defp streamed_handoff_options(overrides) do
    Map.merge(
      %{streaming: true, context_max_tokens: 5_000, handoff_buffer_tokens: 1_000},
      overrides
    )
  end

  defp ask(ctx, deadline, overrides) do
    options =
      Map.merge(
        %{
          model_preparation: {Aikido.ModelRetryTest.Agent, :prepare_provider},
          model_timeout_ms: 100,
          model_max_retries: 2,
          retry_backoff_ms: 20
        },
        Keyword.get(overrides, :options, %{})
      )

    Aikido.AI.ask(ctx.owner, "continue",
      model: "offline",
      actor: ctx.actor,
      client: Keyword.get(overrides, :client, Aikido.ModelRetryTest.Client),
      tools: [],
      llm_opts: Keyword.get(overrides, :llm_opts, []),
      options: options,
      metadata: %{aikido_deadline_at: deadline},
      context: %{aikido_attempt_timing: {Manual, ctx.clock}}
    )
  end

  defp await_attempt(owner, predicate) do
    await_state_value(
      owner,
      fn runtime -> Enum.find(runtime.agent.state.ai.model_attempts, predicate) end,
      timeout: 5_000
    )
  end

  defp await_state(owner, predicate, timeout \\ 5_000) do
    await_state_value(
      owner,
      fn runtime -> if predicate.(runtime.agent.state), do: runtime.agent.state end,
      timeout: timeout
    )
  end

  # These attempt-journal scenarios deliberately select the attempt-first ordering.
  # The run-deadline suite proves the competing run-first ordering and cancellation.
  defp expire_attempt_before_run(ctx, time) do
    :ok = Manual.advance_without_delivery(ctx.clock, time)

    for {_reference, {_target, tag = {_, _, :aikido_attempt_timeout}, due}} <-
          Manual.pending(ctx.clock),
        due <= time do
      assert 1 = Manual.fire(ctx.clock, tag)
    end

    await_state(ctx.owner, &(&1.ai.status == :failed && terminal?(&1.ai)))
    :ok = Manual.advance(ctx.clock, time)
  end

  defp terminal?(ai), do: Enum.any?(ai.model_attempts, &(&1.phase == :terminal))
end
