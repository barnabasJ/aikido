defmodule Aikido.AI.Proxy.CancellationTest do
  use AikidoTest.Case, async: false
  alias Aikido.AI.Proxy

  defmodule Resolver do
    @behaviour Aikido.AI.Proxy.CredentialResolver
    def resolve(_, _, _), do: {:ok, [api_key: "synthetic-cancellation"]}
  end

  defp listener do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
    {:ok, port} = :inet.port(listener)
    on_exit(fn -> :gen_tcp.close(listener) end)
    {listener, "http://127.0.0.1:#{port}/v1"}
  end

  defp target(id, url),
    do: %{
      id: id,
      model: "openai:gpt-4o-mini",
      options: [base_url: url],
      credentials: %{resolver: Resolver, reference: %{id: "synthetic"}}
    }

  test "owner death during response establishment closes the physical connection", %{
    aikido: instance
  } do
    {listener, url} = listener()
    observer = self()

    socket =
      Task.async(fn ->
        {:ok, socket} = :gen_tcp.accept(listener, 15_000)
        {:ok, _} = :gen_tcp.recv(socket, 0, 15_000)
        send(observer, :establishing)
        result = :gen_tcp.recv(socket, 0, 15_000)
        :gen_tcp.close(socket)
        result
      end)

    owner =
      Task.async(fn ->
        Proxy.generate_text(%{targets: [target(:a, url)]}, "hello", instance: instance)
      end)

    assert_receive :establishing, 15_000
    [{_, request}] = Aikido.Durable.members(Aikido.durable_supervisor_name(instance))
    monitor = Process.monitor(request)
    Task.shutdown(owner, :brutal_kill)
    assert_receive {:DOWN, ^monitor, :process, ^request, _}, 5_000
    assert {:error, :closed} = Task.await(socket)
    assert {:error, :timeout} = :gen_tcp.accept(listener, 0)
  end

  test "the original deadline closes an unresponsive connection without retrying", %{
    aikido: instance
  } do
    {listener, url} = listener()

    observer = self()
    ReqLLM.model!("openai:gpt-4o-mini")

    socket =
      Task.async(fn ->
        {:ok, socket} = :gen_tcp.accept(listener, 15_000)
        {:ok, _} = :gen_tcp.recv(socket, 0, 15_000)
        send(observer, :deadline_established)
        result = :gen_tcp.recv(socket, 0, 15_000)
        :gen_tcp.close(socket)
        result
      end)

    config = %{targets: [target(:a, url)], policy: %{timeout_ms: 10_000, max_attempts: 5}}

    owner = Task.async(fn -> Proxy.generate_text(config, "hello", instance: instance) end)
    assert_receive :deadline_established, 10_000
    assert {:error, %Proxy.Errors.RequestFailed{result: result}} = Task.await(owner, 15_000)

    assert result in [:expired, :cancelled]
    assert {:error, :closed} = Task.await(socket)
    assert {:error, :timeout} = :gen_tcp.accept(listener, 0)
  end

  test "owner death during a shared-group cooldown prevents the next dispatch", %{
    aikido: instance
  } do
    {listener, url} = listener()
    {backup, backup_url} = listener()
    observer = self()

    socket =
      Task.async(fn ->
        {:ok, socket} = :gen_tcp.accept(listener, 15_000)
        {:ok, _} = :gen_tcp.recv(socket, 0, 15_000)
        send(observer, {:ready, self()})

        receive do
          :respond -> :ok
        end

        body = ~s({"error":{"message":"capacity","type":"rate_limit_error"}})

        :ok =
          :gen_tcp.send(
            socket,
            "HTTP/1.1 429 Too Many Requests\r\ncontent-type: application/json\r\nretry-after: 10\r\ncontent-length: #{byte_size(body)}\r\nconnection: close\r\n\r\n#{body}"
          )

        :gen_tcp.close(socket)
      end)

    config = %{
      targets: [
        Map.put(target(:a, url), :capacity_group, :shared),
        Map.put(target(:b, backup_url), :capacity_group, :shared)
      ],
      policy: %{max_attempts: 2, timeout_ms: 15_000}
    }

    owner = Task.async(fn -> Proxy.generate_text(config, "hello", instance: instance) end)
    assert_receive {:ready, socket_pid}, 5_000
    [{_, request}] = Aikido.Durable.members(Aikido.durable_supervisor_name(instance))

    assert {:ok, subscription} =
             Aikido.AgentServer.subscribe(
               request,
               "ai.proxy.**",
               fn runtime ->
                 if is_integer(runtime.agent.state.state.request.wait_until),
                   do: {:ok, :waiting},
                   else: :skip
               end,
               once: true
             )

    send(socket_pid, :respond)
    assert_receive {:aikido_subscription, ^subscription, %{result: {:ok, :waiting}}}, 5_000
    monitor = Process.monitor(request)
    Task.shutdown(owner, :brutal_kill)
    assert_receive {:DOWN, ^monitor, :process, ^request, _}, 5_000
    assert {:error, :timeout} = :gen_tcp.accept(backup, 0)
    Task.await(socket)
  end
end
