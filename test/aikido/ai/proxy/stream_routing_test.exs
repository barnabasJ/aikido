defmodule Aikido.AI.Proxy.StreamRoutingTest do
  use AikidoTest.Case, async: false
  alias Aikido.AI.Proxy

  defmodule Resolver do
    @behaviour Proxy.CredentialResolver
    def resolve(%{id: id}, scope, controls) do
      [{^id, owner, token}] = :ets.lookup(:aikido_stream_routing_credentials, id)
      send(owner, {:stream_resolved, id, token, scope, controls[:deadline_at]})
      {:ok, [api_key: token]}
    end
  end

  setup do
    :ets.new(:aikido_stream_routing_credentials, [:named_table, :public])

    :ets.insert(:aikido_stream_routing_credentials, [
      {"a", self(), "synthetic-a-before"},
      {"b", self(), "synthetic-b"}
    ])

    :ok
  end

  defp event(type, data),
    do: "event: #{type}\ndata: #{Jason.encode!(Map.put(data, :type, type))}\n\n"

  defp body(:openai) do
    event("response.created", %{
      response: %{id: "r", model: "gpt-4o-mini", status: "in_progress", output: []}
    }) <>
      event("response.output_text.delta", %{
        item_id: "m",
        output_index: 0,
        content_index: 0,
        delta: "done"
      }) <>
      event("response.completed", %{
        response: %{
          id: "r",
          model: "gpt-4o-mini",
          status: "completed",
          output: [
            %{
              type: "message",
              role: "assistant",
              content: [%{type: "output_text", text: "done", annotations: []}]
            }
          ],
          usage: %{input_tokens: 3, output_tokens: 1, total_tokens: 4}
        }
      })
  end

  defp body(:anthropic) do
    event("message_start", %{
      message: %{
        id: "b",
        type: "message",
        role: "assistant",
        model: "claude-synthetic",
        content: [],
        usage: %{input_tokens: 4, output_tokens: 0}
      }
    }) <>
      event("content_block_start", %{index: 0, content_block: %{type: "text", text: ""}}) <>
      event("content_block_delta", %{index: 0, delta: %{type: "text_delta", text: "done"}}) <>
      event("content_block_stop", %{index: 0}) <>
      event("message_delta", %{
        delta: %{stop_reason: "end_turn", stop_sequence: nil},
        usage: %{output_tokens: 1}
      }) <>
      event("message_stop", %{})
  end

  defp fixture(responses, retry_after, gated?) do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
    {:ok, port} = :inet.port(listener)
    owner = self()

    task =
      Task.async(fn ->
        for {{status, body}, index} <- Enum.with_index(responses) do
          case :gen_tcp.accept(listener, 15_000) do
            {:ok, socket} ->
              {:ok, request} = :gen_tcp.recv(socket, 0, 5_000)
              send(owner, {:stream_wire, index, self(), request})

              if gated? && index == 0 do
                receive do
                  :release_headers -> :ok
                after
                  5_000 -> raise "headers were not released"
                end
              end

              reset = if status == 429, do: "retry-after: #{retry_after}\r\n", else: ""

              :ok =
                :gen_tcp.send(
                  socket,
                  "HTTP/1.1 #{status} response\r\n#{reset}content-type: text/event-stream\r\ncontent-length: #{byte_size(body)}\r\nconnection: close\r\n\r\n#{body}"
                )

              :gen_tcp.close(socket)

            {:error, :closed} ->
              :closed
          end
        end
      end)

    on_exit(fn -> :gen_tcp.close(listener) end)
    {"http://127.0.0.1:#{port}/v1", task, listener}
  end

  defp target(id, model, url),
    do: %{
      id: id,
      model: model,
      options: [base_url: url],
      credentials: %{resolver: Resolver, reference: %{id: to_string(id)}}
    }

  defp rejection,
    do: Jason.encode!(%{error: %{type: "rate_limit_error", message: "synthetic rate window"}})

  test "the same native handle returns before headers and falls back across providers before any consumption",
       %{aikido: instance} do
    {url, socket, _listener} = fixture([{429, rejection()}, {200, body(:anthropic)}], "10", true)

    config = %{
      targets: [
        target(:a, "openai:gpt-4o-mini", url),
        target(:b, "anthropic:claude-sonnet-4-5", url)
      ],
      policy: %{timeout_ms: 10_000}
    }

    assert {:ok, %ReqLLM.StreamResponse{} = stream} =
             Proxy.stream_text(config, "hello", instance: instance)

    assert_receive {:stream_wire, 0, server, first}, 5_000
    assert first =~ "Bearer synthetic-a-before"
    send(server, :release_headers)
    metadata = ReqLLM.StreamResponse.MetadataHandle.await(stream.metadata_handle, 5_000)

    assert %{target_id: :b, initial_target_id: :a, attempt: 2, fallback?: true} =
             metadata.provider_meta.aikido_proxy

    assert metadata.response_source.model.provider == :anthropic
    assert {:ok, %ReqLLM.Response{} = response} = ReqLLM.StreamResponse.to_response(stream)
    assert response.model == metadata.response_source.model.id
    assert ReqLLM.Response.text(response) == "done"
    assert_receive {:stream_resolved, "a", _, _, deadline}
    assert_receive {:stream_resolved, "b", "synthetic-b", _, ^deadline}
    assert_receive {:stream_wire, 1, _, second}
    assert String.downcase(second) =~ "x-api-key: synthetic-b"
    refute_receive {:stream_wire, _, _, _}
    Task.await(socket)
  end

  test "short streaming waits retain the target and resolve rotated authentication afresh", %{
    aikido: instance
  } do
    {url, socket, _listener} = fixture([{429, rejection()}, {200, body(:openai)}], "1", true)
    config = %{targets: [target(:a, "openai:gpt-4o-mini", url)], policy: %{timeout_ms: 20_000}}
    assert {:ok, stream} = Proxy.stream_text(config, "hello", instance: instance)
    assert_receive {:stream_wire, 0, server, first}, 5_000
    assert first =~ "Bearer synthetic-a-before"
    :ets.insert(:aikido_stream_routing_credentials, {"a", self(), "synthetic-a-after"})
    send(server, :release_headers)
    assert {:ok, response} = ReqLLM.StreamResponse.to_response(stream)
    assert ReqLLM.Response.text(response) == "done"

    assert %{target_id: :a, attempt: 2, retried?: true, fallback?: false} =
             Proxy.Provenance.get(response)

    assert_receive {:stream_resolved, "a", "synthetic-a-before", _, deadline}
    assert_receive {:stream_resolved, "a", "synthetic-a-after", _, ^deadline}
    assert_receive {:stream_wire, 1, _, second}
    assert second =~ "Bearer synthetic-a-after"
    refute_receive {:stream_wire, _, _, _}
    Task.await(socket)
  end

  test "a bare native protocol rate error can fallback without changing the streaming protocol",
       %{aikido: instance} do
    failure =
      event("error", %{
        error: %{code: "rate_limit_exceeded", message: "synthetic protocol rejection"}
      })

    {url, socket, _listener} = fixture([{200, failure}, {200, body(:openai)}], "0", true)

    config = %{
      targets: [target(:a, "openai:gpt-4o-mini", url), target(:b, "openai:gpt-4o-mini", url)],
      policy: %{timeout_ms: 20_000, rate_limit_fallback_after_ms: 0}
    }

    assert {:ok, stream} = Proxy.stream_text(config, "hello", instance: instance)
    assert_receive {:stream_wire, 0, server, _}, 5_000
    send(server, :release_headers)
    assert {:ok, response} = ReqLLM.StreamResponse.to_response(stream)
    assert ReqLLM.Response.text(response) == "done"
    assert %{target_id: :b, attempt: 2, fallback?: true} = Proxy.Provenance.get(response)
    assert_receive {:stream_wire, 1, _, _}
    refute_receive {:stream_wire, _, _, _}
    Task.await(socket)
  end

  test "standalone streaming inline authentication stays outside signals and checkpoints", %{
    aikido: instance
  } do
    {url, socket, _listener} = fixture([{200, body(:openai)}], "0", true)
    config = %{targets: [target(:a, "openai:gpt-4o-mini", url)]}
    token = "synthetic-inline-stream-only"

    assert {:ok, stream} =
             Proxy.stream_text(config, "hello",
               instance: instance,
               inline_credentials: %{a: [api_key: token]}
             )

    assert_receive {:stream_wire, 0, server, request}, 5_000
    assert request =~ "Bearer #{token}"
    [{_, host}] = Aikido.Durable.members(Aikido.durable_supervisor_name(instance))

    snapshot =
      host
      |> :sys.get_state()
      |> Map.fetch!(:user_state)
      |> Aikido.Durable.AgentServer.dump_state()
      |> then(&Aikido.Durable.AgentServer.load_state(2, &1))

    refute inspect(snapshot, limit: :infinity) =~ token
    refute inspect(snapshot, limit: :infinity) =~ "#Function"

    assert {:ok, subscription} =
             Aikido.AgentServer.subscribe(host, "ai.proxy.**", fn _, event ->
               {:ok, event.signal}
             end)

    send(server, :release_headers)
    assert {:ok, response} = ReqLLM.StreamResponse.to_response(stream)
    assert ReqLLM.Response.text(response) == "done"
    assert_receive {:aikido_subscription, ^subscription, %{result: {:ok, signal}}}, 5_000
    refute inspect(signal, limit: :infinity) =~ token
    refute_receive {:stream_resolved, _, _, _, _}
    Task.await(socket)
  end

  test "response activity before an explicit protocol rate error is ambiguous and never switches",
       %{aikido: instance} do
    prefix =
      event("response.created", %{
        response: %{id: "r", model: "gpt-4o-mini", status: "in_progress", output: []}
      })

    failure =
      event("error", %{
        error: %{code: "rate_limit_exceeded", message: "synthetic protocol rejection"}
      })

    {url, socket, listener} = fixture([{200, prefix <> failure}, {200, body(:openai)}], "0", true)

    config = %{
      targets: [target(:a, "openai:gpt-4o-mini", url), target(:b, "openai:gpt-4o-mini", url)]
    }

    assert {:ok, stream} = Proxy.stream_text(config, "hello", instance: instance)
    assert_receive {:stream_wire, 0, server, _}, 5_000
    send(server, :release_headers)
    metadata = ReqLLM.StreamResponse.MetadataHandle.await(stream.metadata_handle, 5_000)
    assert metadata.response_activity?
    assert metadata.error_code == "rate_limit_exceeded"

    assert {:error, %Proxy.Errors.RequestFailed{result: :failed, failure_kind: :uncertain}} =
             ReqLLM.StreamResponse.to_response(stream)

    refute_receive {:stream_wire, 1, _, _}
    refute_receive {:stream_resolved, "b", _, _, _}
    :gen_tcp.close(listener)
    Task.await(socket)
  end

  test "closing an exposed stream during a rate wait prevents the next dispatch", %{
    aikido: instance
  } do
    {url, socket, listener} = fixture([{429, rejection()}, {200, body(:openai)}], "1", true)
    config = %{targets: [target(:a, "openai:gpt-4o-mini", url)], policy: %{timeout_ms: 20_000}}
    assert {:ok, stream} = Proxy.stream_text(config, "hello", instance: instance)
    assert_receive {:stream_wire, 0, server, _}, 5_000
    [{_, request}] = Aikido.Durable.members(Aikido.durable_supervisor_name(instance))

    selector = fn runtime ->
      if is_integer(runtime.agent.state.state.request.wait_until),
        do: {:ok, :waiting},
        else: :skip
    end

    assert {:ok, subscription} =
             Aikido.AgentServer.subscribe(request, "ai.proxy.**", selector, once: true)

    send(server, :release_headers)
    assert_receive {:aikido_subscription, ^subscription, %{result: {:ok, :waiting}}}, 5_000
    assert :ok = ReqLLM.StreamResponse.close(stream)
    AikidoTest.LifecycleWait.await_down(request, 5_000)
    :gen_tcp.close(listener)
    Task.await(socket)
    refute_receive {:stream_wire, 1, _, _}
    assert_receive {:stream_resolved, "a", _, _, _}
    refute_receive {:stream_resolved, "a", _, _, _}
  end
end
