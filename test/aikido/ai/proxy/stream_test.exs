defmodule Aikido.AI.Proxy.StreamTest do
  use AikidoTest.Case, async: false
  alias Aikido.AI.Proxy
  require Ash.Tracer

  defmodule Resolver do
    @behaviour Aikido.AI.Proxy.CredentialResolver
    def resolve(_, _, _), do: {:ok, [api_key: "synthetic-stream"]}
  end

  defp event(type, data),
    do: "event: #{type}\ndata: #{Jason.encode!(Map.put(data, :type, type))}\n\n"

  defp events do
    event("response.created", %{
      response: %{id: "r", model: "gpt-4o-mini", status: "in_progress", output: []}
    }) <>
      event("response.output_text.delta", %{
        item_id: "m",
        output_index: 0,
        content_index: 0,
        delta: "hello"
      }) <>
      event("response.completed", %{
        response: %{
          id: "r",
          model: "gpt-4o-mini",
          status: "completed",
          output: [
            %{
              type: "message",
              id: "m",
              role: "assistant",
              content: [%{type: "output_text", text: "hello", annotations: []}]
            }
          ],
          usage: %{input_tokens: 3, output_tokens: 1, total_tokens: 4}
        }
      })
  end

  defp socket_fixture(body) do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
    {:ok, port} = :inet.port(listener)

    task =
      Task.async(fn ->
        {:ok, socket} = :gen_tcp.accept(listener, 15_000)
        {:ok, request} = :gen_tcp.recv(socket, 0, 15_000)

        :ok =
          :gen_tcp.send(
            socket,
            "HTTP/1.1 200 OK\r\ncontent-type: text/event-stream\r\ncontent-length: #{byte_size(body)}\r\nconnection: close\r\n\r\n#{body}"
          )

        :gen_tcp.close(socket)
        request
      end)

    on_exit(fn -> :gen_tcp.close(listener) end)

    config = %{
      targets: [
        %{
          id: :a,
          model: "openai:gpt-4o-mini",
          options: [base_url: "http://127.0.0.1:#{port}/v1"],
          credentials: %{resolver: Resolver, reference: %{id: "synthetic"}}
        }
      ]
    }

    {config, task}
  end

  test "native stream materializes generation and final metadata", %{aikido: instance} do
    {config, task} = socket_fixture(events())

    assert {:ok, %ReqLLM.StreamResponse{} = stream} =
             Proxy.stream_text(config, "hello", instance: instance)

    assert {:ok, %ReqLLM.Response{} = response} = ReqLLM.StreamResponse.to_response(stream)
    assert ReqLLM.Response.text(response) == "hello"
    assert response.usage.output_tokens == 1

    assert %{provider: "openai", selected_model: "gpt-4o-mini", target_id: :a} =
             response.provider_meta.aikido_proxy

    assert Proxy.Provenance.message(response).metadata.aikido_proxy ==
             response.provider_meta.aikido_proxy

    assert Task.await(task) =~ "Bearer synthetic-stream"
  end

  test "fragmented tool arguments preserve native IDs and commit before exposure", %{
    aikido: instance
  } do
    item = %{
      type: "function_call",
      id: "fc_fragment",
      call_id: "call_fragment",
      name: "identity",
      arguments: ""
    }

    complete = %{item | arguments: ~s({"value":"ok"})}

    body =
      event("response.created", %{
        response: %{id: "r", model: "gpt-4o-mini", status: "in_progress", output: []}
      }) <>
        event("response.output_item.added", %{output_index: 0, item: item}) <>
        event("response.function_call_arguments.delta", %{output_index: 0, delta: ~s({"value":)}) <>
        event("response.function_call_arguments.delta", %{output_index: 0, delta: ~s("ok"})}) <>
        event("response.output_item.done", %{output_index: 0, item: complete}) <>
        event("response.completed", %{
          response: %{
            id: "r",
            model: "gpt-4o-mini",
            status: "completed",
            output: [complete],
            usage: %{input_tokens: 3, output_tokens: 2, total_tokens: 5}
          }
        })

    {config, socket} = socket_fixture(body)
    assert {:ok, stream} = Proxy.stream_text(config, "hello", instance: instance)
    [{_, request}] = Aikido.Durable.members(Aikido.durable_supervisor_name(instance))

    observed =
      Stream.each(stream.stream, fn chunk ->
        assert %{provider: "openai", target_id: :a} = chunk.metadata.aikido_proxy

        if chunk.type == :tool_call do
          assert {:ok, true} =
                   Aikido.AgentServer.state(
                     request,
                     &{:ok, &1.agent.state.state.request.committed?}
                   )
        end
      end)

    assert {:ok, response} = ReqLLM.StreamResponse.to_response(%{stream | stream: observed})
    assert [call] = response.message.tool_calls
    assert call.id == "call_fragment"
    assert ReqLLM.ToolCall.args_map(call) == %{"value" => "ok"}
    Task.await(socket)
  end

  test "consumer halt and explicit close retire the metadata handle", %{aikido: instance} do
    {config, task} = socket_fixture(events())
    assert {:ok, stream} = Proxy.stream_text(config, "hello", instance: instance)
    monitor = Process.monitor(stream.metadata_handle)
    assert [_] = Enum.take(stream.stream, 1)
    assert :ok = ReqLLM.StreamResponse.close(stream)
    assert_receive {:DOWN, ^monitor, :process, _, _}
    Task.await(task)
  end

  test "generation is committed before exposure; lazy failure retains its cause and cannot fall back",
       %{aikido: instance} do
    partial =
      event("response.created", %{
        response: %{id: "r", model: "gpt-4o-mini", status: "in_progress", output: []}
      }) <>
        event("response.output_text.delta", %{
          item_id: "m",
          output_index: 0,
          content_index: 0,
          delta: "partial"
        }) <>
        event("response.failed", %{
          response: %{
            id: "r",
            model: "gpt-4o-mini",
            status: "failed",
            error: %{code: "server_error", message: "private-provider-message"}
          }
        })

    {config, socket} = socket_fixture(partial)
    {:ok, unused} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
    {:ok, port} = :inet.port(unused)
    on_exit(fn -> :gen_tcp.close(unused) end)

    backup =
      hd(config.targets)
      |> Map.put(:id, :b)
      |> Map.put(:options, base_url: "http://127.0.0.1:#{port}/v1")

    config = Map.merge(config, %{targets: config.targets ++ [backup], policy: %{max_attempts: 2}})
    assert {:ok, stream} = Proxy.stream_text(config, "hello", instance: instance)
    [{_, request}] = Aikido.Durable.members(Aikido.durable_supervisor_name(instance))
    observer = self()

    error =
      assert_raise Proxy.Errors.RequestFailed, fn ->
        Enum.each(stream.stream, fn chunk ->
          if Aikido.AiReact.ModelStream.generation_progress?(chunk) do
            assert {:ok, true} =
                     Aikido.AgentServer.state(
                       request,
                       &{:ok, &1.agent.state.state.request.committed?}
                     )

            send(observer, {:exposed, chunk.text})
          end
        end)
      end

    assert error.result == :partial_output
    assert inspect(error.cause, limit: :infinity) =~ "private-provider-message"
    assert_receive {:exposed, "partial"}
    refute_receive {:exposed, _}
    assert {:error, :timeout} = :gen_tcp.accept(unused, 0)
    ReqLLM.StreamResponse.close(stream)
    Task.await(socket)
  end

  test "heartbeat does not commit; owner death closes an active upstream socket", %{
    aikido: instance
  } do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
    {:ok, port} = :inet.port(listener)
    observer = self()

    socket_task =
      Task.async(fn ->
        {:ok, socket} = :gen_tcp.accept(listener, 15_000)
        {:ok, _} = :gen_tcp.recv(socket, 0, 15_000)

        :ok =
          :gen_tcp.send(
            socket,
            "HTTP/1.1 200 OK\r\ncontent-type: text/event-stream\r\ntransfer-encoding: chunked\r\n\r\n"
          )

        heartbeat = ": heartbeat\n\n"

        :ok =
          :gen_tcp.send(
            socket,
            Integer.to_string(byte_size(heartbeat), 16) <> "\r\n" <> heartbeat <> "\r\n"
          )

        send(observer, :heartbeat_sent)
        result = :gen_tcp.recv(socket, 0, 15_000)
        :gen_tcp.close(socket)
        result
      end)

    on_exit(fn -> :gen_tcp.close(listener) end)

    model = %{
      targets: [
        %{
          id: :a,
          model: "openai:gpt-4o-mini",
          options: [base_url: "http://127.0.0.1:#{port}/v1"],
          credentials: %{resolver: Resolver, reference: %{id: "synthetic"}}
        }
      ]
    }

    owner =
      Task.async(fn ->
        result = Proxy.stream_text(model, "hello", instance: instance)
        send(observer, {:opened, result})

        receive do
          :finish -> :ok
        end
      end)

    assert_receive {:opened, {:ok, stream}}, 5_000
    assert_receive :heartbeat_sent, 5_000
    metadata_monitor = Process.monitor(stream.metadata_handle)
    [{_, request}] = Aikido.Durable.members(Aikido.durable_supervisor_name(instance))

    assert {:ok, false} =
             Aikido.AgentServer.state(request, &{:ok, &1.agent.state.state.request.committed?})

    request_monitor = Process.monitor(request)
    send(owner.pid, :finish)
    assert :ok = Task.await(owner)
    assert_receive {:DOWN, ^metadata_monitor, :process, _, _}, 5_000
    assert_receive {:DOWN, ^request_monitor, :process, ^request, _}, 5_000
    assert {:error, :closed} = Task.await(socket_task)
  end

  test "native streams retain request ancestry and restore a different consumer span", %{
    aikido: instance
  } do
    {config, socket} = socket_fixture(events())
    observer = self()
    port = URI.parse(hd(config.targets).options[:base_url]).port
    handler = {__MODULE__, :transport_context, make_ref()}

    :ok =
      :telemetry.attach(
        handler,
        [:finch, :request, :start],
        fn _, _, metadata, receiver ->
          if metadata.request.port == port,
            do:
              send(
                receiver,
                {:native_stream_transport_context, Ash.Tracer.Simple.get_span_context()}
              )
        end,
        observer
      )

    on_exit(fn -> :telemetry.detach(handler) end)

    {stream, request_context} =
      Ash.Tracer.span :custom, "proxy-stream-request", Ash.Tracer.Simple do
        context = Ash.Tracer.Simple.get_span_context()

        assert {:ok, stream} =
                 Proxy.stream_text(config, "hello",
                   instance: instance,
                   scope: %{tracer: Ash.Tracer.Simple}
                 )

        assert Ash.Tracer.Simple.get_span_context() == context
        {stream, context}
      end

    Ash.Tracer.span :custom, "proxy-stream-consumer", Ash.Tracer.Simple do
      consumer_context = Ash.Tracer.Simple.get_span_context()
      refute consumer_context == request_context

      observed =
        Stream.each(stream.stream, fn _chunk ->
          context = Ash.Tracer.Simple.get_span_context()
          refute context == consumer_context
          assert context.pid == request_context.pid
        end)

      assert {:ok, _} = ReqLLM.StreamResponse.to_response(%{stream | stream: observed})
      assert Ash.Tracer.Simple.get_span_context() == consumer_context
    end

    Task.await(socket)
    assert_receive {:native_stream_transport_context, transport_context}
    refute is_nil(transport_context[:parent_id])
    assert transport_context.pid == request_context.pid
  end

  test "a deadline after generation returns a structured partial-output failure and closes upstream",
       %{aikido: instance} do
    ReqLLM.model!("openai:gpt-4o-mini")
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
    {:ok, port} = :inet.port(listener)
    on_exit(fn -> :gen_tcp.close(listener) end)

    socket =
      Task.async(fn ->
        {:ok, connection} = :gen_tcp.accept(listener, 15_000)
        {:ok, _} = :gen_tcp.recv(connection, 0, 15_000)

        body =
          event("response.created", %{
            response: %{id: "r", model: "gpt-4o-mini", status: "in_progress", output: []}
          }) <>
            event("response.output_text.delta", %{
              item_id: "m",
              output_index: 0,
              content_index: 0,
              delta: "partial"
            })

        :ok =
          :gen_tcp.send(
            connection,
            "HTTP/1.1 200 OK\r\ncontent-type: text/event-stream\r\ntransfer-encoding: chunked\r\n\r\n" <>
              Integer.to_string(byte_size(body), 16) <> "\r\n" <> body <> "\r\n"
          )

        result = :gen_tcp.recv(connection, 0, 15_000)
        :gen_tcp.close(connection)
        result
      end)

    config = %{
      targets: [
        %{
          id: :a,
          model: "openai:gpt-4o-mini",
          options: [base_url: "http://127.0.0.1:#{port}/v1"],
          credentials: %{resolver: Resolver, reference: %{id: "synthetic"}}
        }
      ],
      policy: %{timeout_ms: 5000, max_attempts: 2}
    }

    assert {:ok, stream} = Proxy.stream_text(config, "hello", instance: instance)

    assert {:error, %Proxy.Errors.RequestFailed{result: :partial_output}} =
             ReqLLM.StreamResponse.to_response(stream)

    assert {:error, :closed} = Task.await(socket)
    assert {:error, :timeout} = :gen_tcp.accept(listener, 0)
  end
end
