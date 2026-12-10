defmodule Aikido.AI.Proxy.TracingTest do
  use AikidoTest.Case, async: false
  require Ash.Tracer
  alias Aikido.AI.Proxy
  alias AikidoTest.Support.TestTracer

  defmodule Resolver do
    @behaviour Aikido.AI.Proxy.CredentialResolver
    def resolve(_, scope, _) do
      send(scope.context.shared.observer, {:resolver_trace, TestTracer.get_span_context()})
      {:ok, [api_key: "synthetic-tracing"]}
    end
  end

  setup do
    start_supervised!(TestTracer)
    :ok
  end

  defp fixture(status, body, headers, following) do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
    {:ok, port} = :inet.port(listener)
    on_exit(fn -> :gen_tcp.close(listener) end)

    task =
      Task.async(fn ->
        for {status, body, headers} <- [{status, body, headers} | following] do
          {:ok, socket} = :gen_tcp.accept(listener, 15_000)
          {:ok, _} = :gen_tcp.recv(socket, 0, 15_000)

          :ok =
            :gen_tcp.send(
              socket,
              "HTTP/1.1 #{status} response\r\n#{headers}content-type: application/json\r\ncontent-length: #{byte_size(body)}\r\nconnection: close\r\n\r\n#{body}"
            )

          :gen_tcp.close(socket)
        end
      end)

    {"http://127.0.0.1:#{port}/v1", task}
  end

  defp target(id, url),
    do: %{
      id: id,
      model: "openai:gpt-4o-mini",
      capacity_group: :shared,
      options: [base_url: url],
      credentials: %{resolver: Resolver, reference: %{id: "synthetic"}}
    }

  test "native Ash ancestry crosses resolution, cooldown, cached retry, transport and result signals",
       %{aikido: instance} do
    {primary, first} =
      fixture(429, ~s({"error":{"code":"rate_limit_exceeded"}}), "retry-after: 1\r\n", [
        {200,
         Jason.encode!(%{
           id: "synthetic",
           model: "gpt-4o-mini",
           status: "completed",
           output: [
             %{
               type: "message",
               role: "assistant",
               content: [%{type: "output_text", text: "done", annotations: []}]
             }
           ]
         }), ""}
      ])

    observer = self()

    root =
      Ash.Tracer.span :custom, "proxy-trace-root", TestTracer do
        root = TestTracer.get_span_context()

        assert {:ok, _} =
                 Proxy.generate_text(
                   %{
                     targets: [target(:a, primary)],
                     policy: %{max_attempts: 2}
                   },
                   "hello",
                   instance: instance,
                   scope: %{tracer: TestTracer, context: %{shared: %{observer: observer}}}
                 )

        assert TestTracer.get_span_context() == root
        root
      end

    assert_receive {:resolver_trace, first_resolver}
    assert_receive {:resolver_trace, second_resolver}
    assert first_resolver != second_resolver
    spans = TestTracer.get_spans()

    for context <- [first_resolver, second_resolver] do
      assert descendant?(context, root, spans)
    end

    assert Enum.count(spans, &match?({:start, _, {:custom, :aikido_proxy_attempt}, _}, &1)) == 2

    assert Enum.count(spans, &match?({:start, _, {:custom, :aikido_proxy_credentials}, _}, &1)) ==
             2

    assert Enum.any?(spans, &match?({:start, _, {:custom, :aikido_proxy_wait}, _}, &1))

    assert Enum.any?(
             spans,
             &match?({:start, _, {:custom, :aikido_signal}, "ai.proxy.attempt_result"}, &1)
           )

    assert TestTracer.get_span_context() == nil
    Task.await(first)
  end

  test "deferred callbacks restore the consumer's previous native tracer context on success and error" do
    TestTracer.set_span_context(:consumer_parent)

    assert :work =
             Proxy.Tracing.with_context(%{TestTracer => :attempt_parent}, fn ->
               assert TestTracer.get_span_context() == :attempt_parent
               :work
             end)

    assert TestTracer.get_span_context() == :consumer_parent

    assert_raise RuntimeError, fn ->
      Proxy.Tracing.with_context(%{TestTracer => :attempt_parent}, fn -> raise "synthetic" end)
    end

    assert TestTracer.get_span_context() == :consumer_parent
    TestTracer.set_span_context(nil)
  end

  defp descendant?(nil, _, _), do: false
  defp descendant?(root, root, _), do: true

  defp descendant?(context, root, spans) do
    case Enum.find(spans, &match?({:parent, ^context, _, _}, &1)) do
      {:parent, _, parent, _} -> descendant?(parent, root, spans)
      nil -> false
    end
  end
end
