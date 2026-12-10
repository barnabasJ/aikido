defmodule Aikido.AI.Proxy.WebSocketTest do
  use AikidoTest.Case, async: false
  alias Aikido.AI.Proxy

  defmodule Resolver do
    @behaviour Aikido.AI.Proxy.CredentialResolver
    def resolve(_, _, _), do: {:ok, [api_key: "synthetic-websocket"]}
  end

  defp events do
    [
      %{
        type: "response.created",
        response: %{id: "ws-response", model: "gpt-4o-mini", status: "in_progress", output: []}
      },
      %{
        type: "response.output_text.delta",
        delta: "hello",
        item_id: "m",
        output_index: 0,
        content_index: 0
      },
      %{
        type: "response.completed",
        response: %{
          id: "ws-response",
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
          usage: %{input_tokens: 2, output_tokens: 1, total_tokens: 3}
        }
      }
    ]
  end

  defp fixture(mode) do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
    {:ok, port} = :inet.port(listener)
    on_exit(fn -> :gen_tcp.close(listener) end)
    owner = self()
    task = Task.async(fn -> serve(listener, mode, owner) end)

    config = %{
      targets: [
        %{
          id: :native,
          model: "openai:gpt-4o-mini",
          options: [
            base_url: "http://127.0.0.1:#{port}/v1",
            provider_options: [openai_stream_transport: :websocket]
          ],
          credentials: %{resolver: Resolver, reference: %{id: "synthetic"}}
        }
      ],
      policy: %{max_attempts: 1, timeout_ms: 10_000}
    }

    {config, task}
  end

  defp serve(listener, mode, owner) do
    {:ok, socket} = :gen_tcp.accept(listener, 15_000)
    {headers, _} = receive_headers(socket, "")
    [_, key] = Regex.run(~r/sec-websocket-key:\s*([^\r\n]+)/i, headers)
    accept = :crypto.hash(:sha, key <> "258EAFA5-E914-47DA-95CA-C5AB0DC85B11") |> Base.encode64()

    :ok =
      :gen_tcp.send(
        socket,
        "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: #{accept}\r\n\r\n"
      )

    assert {1, payload} = receive_frame(socket)
    request = Jason.decode!(payload)
    send(owner, {:native_dispatch, :websocket, request})
    assert headers =~ "Bearer synthetic-websocket"

    case mode do
      :success ->
        Enum.each(events(), &:gen_tcp.send(socket, frame(1, Jason.encode!(&1))))
        closed = receive_frame(socket)
        :gen_tcp.close(socket)
        closed

      :fallback ->
        :ok = :gen_tcp.send(socket, frame(8, <<1009::16, "synthetic size limit">>))
        :gen_tcp.close(socket)
        serve_http(listener, owner)

      :quota ->
        error = %{
          type: "error",
          error: %{code: "rate_limit_exceeded", message: "synthetic quota window"}
        }

        :ok = :gen_tcp.send(socket, frame(1, Jason.encode!(error)))
        _closed = receive_frame(socket)
        :gen_tcp.close(socket)
        serve(listener, :success, owner)

      :close ->
        [created, delta, _] = events()
        for event <- [created, delta], do: :gen_tcp.send(socket, frame(1, Jason.encode!(event)))
        closed = receive_frame(socket)
        :gen_tcp.close(socket)
        closed
    end
  end

  defp serve_http(listener, owner) do
    {:ok, socket} = :gen_tcp.accept(listener, 15_000)
    {headers, rest} = receive_headers(socket, "")
    assert headers =~ "POST "
    [_, length] = Regex.run(~r/content-length:\s*(\d+)/i, headers)
    remaining = String.to_integer(length) - byte_size(rest)
    body = if remaining > 0, do: rest <> receive_bytes(socket, remaining), else: rest
    send(owner, {:native_dispatch, :http, Jason.decode!(body)})
    body = Enum.map_join(events(), "", &("data: " <> Jason.encode!(&1) <> "\n\n"))

    :ok =
      :gen_tcp.send(
        socket,
        "HTTP/1.1 200 OK\r\ncontent-type: text/event-stream\r\ncontent-length: #{byte_size(body)}\r\nconnection: close\r\n\r\n#{body}"
      )

    :gen_tcp.close(socket)
    :ok
  end

  defp receive_headers(socket, data) do
    case :binary.split(data, "\r\n\r\n") do
      [headers, rest] -> {headers, rest}
      [_] -> receive_headers(socket, data <> receive_bytes(socket, 0))
    end
  end

  defp receive_bytes(socket, length) do
    {:ok, bytes} = :gen_tcp.recv(socket, length, 15_000)
    bytes
  end

  defp receive_frame(socket) do
    case :gen_tcp.recv(socket, 2, 15_000) do
      {:error, :closed} ->
        :closed

      {:ok, <<_fin::1, _rsv::3, opcode::4, masked::1, size::7>>} ->
        length =
          case size do
            126 -> :binary.decode_unsigned(receive_bytes(socket, 2))
            127 -> :binary.decode_unsigned(receive_bytes(socket, 8))
            value -> value
          end

        mask = if masked == 1, do: receive_bytes(socket, 4), else: nil
        bytes = if length == 0, do: "", else: receive_bytes(socket, length)

        bytes =
          if mask,
            do:
              :crypto.exor(bytes, binary_part(:binary.copy(mask, div(length, 4) + 1), 0, length)),
            else: bytes

        {opcode, bytes}
    end
  end

  defp frame(opcode, payload) do
    prefix =
      if byte_size(payload) < 126,
        do: <<1::1, 0::3, opcode::4, 0::1, byte_size(payload)::7>>,
        else: <<1::1, 0::3, opcode::4, 0::1, 126::7, byte_size(payload)::16>>

    prefix <> payload
  end

  test "native WebSocket streaming retains chunks, response metadata and producing model", %{
    aikido: instance
  } do
    {config, task} = fixture(:success)
    assert {:ok, stream} = Proxy.stream_text(config, "hello", instance: instance)
    assert {:ok, response} = ReqLLM.StreamResponse.to_response(stream)
    assert ReqLLM.Response.text(response) == "hello"
    assert %{attempt: 1, target_id: :native} = Proxy.Provenance.get(response)
    assert_receive {:native_dispatch, :websocket, %{"type" => "response.create"}}
    refute_receive {:native_dispatch, :http, _}
    assert Task.await(task) in [:closed, {8, ""}]
  end

  test "native WebSocket size fallback stays within one proxy target call", %{aikido: instance} do
    {config, task} = fixture(:fallback)
    assert {:ok, stream} = Proxy.stream_text(config, "hello", instance: instance)
    assert {:ok, response} = ReqLLM.StreamResponse.to_response(stream)
    assert ReqLLM.Response.text(response) == "hello"
    assert %{attempt: 1, fallback?: false} = Proxy.Provenance.get(response)
    assert_receive {:native_dispatch, :websocket, %{"type" => "response.create"}}
    assert_receive {:native_dispatch, :http, %{"model" => "gpt-4o-mini"}}
    refute_receive {:native_dispatch, _, _}
    assert Task.await(task) == :ok
  end

  test "consumer halt closes the native WebSocket without dispatching another target", %{
    aikido: instance
  } do
    {config, task} = fixture(:close)
    assert {:ok, stream} = Proxy.stream_text(config, "hello", instance: instance)
    assert Enum.take(stream.stream, 1) != []
    assert_receive {:native_dispatch, :websocket, _}
    assert Task.await(task) in [:closed, {8, ""}]
    refute_receive {:native_dispatch, :http, _}
  end

  test "native WebSocket protocol rejection falls back through the same stream handle", %{
    aikido: instance
  } do
    {config, socket} = fixture(:quota)
    [primary] = config.targets

    config = %{
      config
      | targets: [primary, %{primary | id: :backup}],
        policy: %{max_attempts: 2, timeout_ms: 20_000, rate_limit_fallback_after_ms: 0}
    }

    assert {:ok, stream} = Proxy.stream_text(config, "hello", instance: instance)
    assert {:ok, response} = ReqLLM.StreamResponse.to_response(stream)
    assert ReqLLM.Response.text(response) == "hello"

    assert %{target_id: :backup, initial_target_id: :native, attempt: 2, fallback?: true} =
             Proxy.Provenance.get(response)

    assert_receive {:native_dispatch, :websocket, _}
    assert_receive {:native_dispatch, :websocket, _}
    refute_receive {:native_dispatch, _, _}
    Task.await(socket, 5_000)
  end
end
