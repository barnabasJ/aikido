defmodule Aikido.AI.Proxy.BufferedTest do
  use AikidoTest.Case, async: false
  alias Aikido.AI.Proxy

  defmodule Resolver do
    @behaviour Aikido.AI.Proxy.CredentialResolver
    def resolve(reference, scope, controls) do
      observer = get_in(scope, [:context, :shared, :observer])

      if observer,
        do: send(observer, {:resolved, reference.id, scope[:actor], controls[:deadline_at]})

      {:ok, [api_key: "synthetic-#{reference.id}"]}
    end
  end

  defmodule OAuthResolver do
    @behaviour Aikido.AI.Proxy.CredentialResolver
    def resolve(_, _, _) do
      {:ok,
       [
         auth_mode: :oauth,
         access_token: "synthetic-opaque-oauth-token",
         chatgpt_account_id: "synthetic-chatgpt-account"
       ]}
    end
  end

  defmodule RemovedResolver do
    def no_longer_resolves, do: :removed
  end

  defp fixture(status, body, content_type \\ "application/json") do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
    {:ok, port} = :inet.port(listener)
    observer = self()

    task =
      Task.async(fn ->
        {:ok, socket} = :gen_tcp.accept(listener, 15_000)
        {:ok, request} = :gen_tcp.recv(socket, 0, 15_000)
        send(observer, {:dispatch, port, request})

        reset = if status == 429, do: "retry-after: 30\r\n", else: ""

        response =
          "HTTP/1.1 #{status} response\r\n#{reset}content-type: #{content_type}\r\ncontent-length: #{byte_size(body)}\r\nconnection: close\r\n\r\n#{body}"

        :ok = :gen_tcp.send(socket, response)
        :gen_tcp.close(socket)
      end)

    on_exit(fn -> :gen_tcp.close(listener) end)
    {"http://127.0.0.1:#{port}/v1", port, task}
  end

  defp success_body(model \\ "gpt-4o-mini") do
    Jason.encode!(%{
      id: "synthetic-response",
      object: "chat.completion",
      created: 1,
      model: model,
      status: "completed",
      output: [
        %{
          type: "message",
          role: "assistant",
          content: [%{type: "output_text", text: "hello", annotations: []}]
        }
      ],
      choices: [
        %{index: 0, message: %{role: "assistant", content: "hello"}, finish_reason: "stop"}
      ],
      usage: %{prompt_tokens: 3, completion_tokens: 1, total_tokens: 4}
    })
  end

  defp target(id, url),
    do: %{
      id: id,
      model: "openai:gpt-4o-mini",
      options: [base_url: url],
      credentials: %{resolver: Resolver, reference: %{id: to_string(id)}}
    }

  defp oauth_configuration(url) do
    %{
      targets: [
        %{
          id: :oauth,
          model: "openai_codex:gpt-5.3-codex-spark",
          options: [base_url: url],
          credentials: %{resolver: OAuthResolver, reference: %{id: "synthetic-oauth-reference"}}
        }
      ],
      policy: %{timeout_ms: 20_000}
    }
  end

  test "native OAuth account selection reaches the actual provider request", %{aikido: instance} do
    {url, port, task} = fixture(200, success_body("gpt-5.3-codex-spark"))

    config = oauth_configuration(url)

    assert {:ok, %ReqLLM.Response{}} = Proxy.generate_text(config, "hello", instance: instance)
    assert_receive {:dispatch, ^port, request}
    assert String.downcase(request) =~ "chatgpt-account-id: synthetic-chatgpt-account"
    assert request =~ "Bearer synthetic-opaque-oauth-token"
    assert Task.await(task) == :ok
  end

  test "native OAuth account selection reaches a streaming provider request", %{aikido: instance} do
    events = [
      %{
        type: "response.output_text.delta",
        delta: "hello",
        item_id: "m",
        output_index: 0,
        content_index: 0
      },
      %{type: "response.completed", response: Jason.decode!(success_body("gpt-5.3-codex-spark"))}
    ]

    body = Enum.map_join(events, "", &("data: " <> Jason.encode!(&1) <> "\n\n"))
    {url, port, task} = fixture(200, body, "text/event-stream")

    assert {:ok, stream} =
             Proxy.stream_text(oauth_configuration(url), "hello", instance: instance)

    try do
      assert {:ok, %ReqLLM.Response{} = response} = ReqLLM.StreamResponse.to_response(stream)
      assert ReqLLM.Response.text(response) == "hello"
      assert_receive {:dispatch, ^port, request}
      assert String.downcase(request) =~ "chatgpt-account-id: synthetic-chatgpt-account"
      assert request =~ "Bearer synthetic-opaque-oauth-token"
      assert Task.await(task) == :ok
    after
      ReqLLM.StreamResponse.close(stream)
    end
  end

  test "native response, scoped resolution and exactly one local socket dispatch", %{
    aikido: instance
  } do
    {url, port, task} = fixture(200, success_body())
    config = %{targets: [target(:a, url)]}

    assert {:ok, %ReqLLM.Response{} = response} =
             Proxy.generate_text(config, "hello",
               instance: instance,
               scope: %{actor: %{id: "caller"}, context: %{shared: %{observer: self()}}}
             )

    assert ReqLLM.Response.text(response) == "hello"

    assert %{
             provider: "openai",
             selected_model: "gpt-4o-mini",
             target_id: :a,
             attempt: 1,
             fallback?: false
           } = response.message.metadata.aikido_proxy

    assert List.last(response.context.messages).metadata.aikido_proxy ==
             response.message.metadata.aikido_proxy

    assert_receive {:resolved, "a", %{id: "caller"}, deadline}
    assert is_integer(deadline)
    assert_receive {:dispatch, ^port, request}
    assert request =~ "Bearer synthetic-a"
    assert Task.await(task) == :ok
  end

  test "safe 429 advances with fresh credentials and one dispatch on each target", %{
    aikido: instance
  } do
    {first, first_port, first_task} =
      fixture(
        429,
        Jason.encode!(%{error: %{message: "synthetic capacity", type: "rate_limit_error"}})
      )

    {second, second_port, second_task} = fixture(200, success_body())

    config = %{
      name: "fast",
      id: "route-v2",
      targets: [target(:a, first), target(:b, second)],
      policy: %{max_attempts: 2}
    }

    assert {:ok, %ReqLLM.Response{} = response} =
             Proxy.generate_text(config, "hello", instance: instance)

    assert %{
             proxy_name: "fast",
             proxy_revision: "route-v2",
             target_id: :b,
             attempt: 2,
             fallback?: true
           } = response.message.metadata.aikido_proxy

    assert_receive {:dispatch, ^first_port, _}
    assert_receive {:dispatch, ^second_port, _}
    assert :ok = Task.await(first_task)
    assert :ok = Task.await(second_task)
  end

  test "application telemetry payload settings reach native ReqLLM unchanged", %{aikido: instance} do
    observer = self()
    handler = {__MODULE__, :payload_policy, make_ref()}

    :ok =
      :telemetry.attach(
        handler,
        [:req_llm, :request, :start],
        fn _, _, metadata, receiver ->
          send(receiver, {:native_request_payload, Map.get(metadata, :request_payload)})
        end,
        observer
      )

    on_exit(fn -> :telemetry.detach(handler) end)

    for {policy, expected?} <- [nil: false, raw: true, none: false] do
      {url, port, task} = fixture(200, success_body())
      options = if policy, do: [telemetry: [payloads: policy]], else: []

      assert {:ok, _} =
               Proxy.generate_text(
                 %{targets: [target(:a, url)]},
                 "synthetic payload policy",
                 Keyword.put(options, :instance, instance)
               )

      assert_receive {:native_request_payload, payload}
      assert payload != nil == expected?
      if expected?, do: assert(inspect(payload, limit: :infinity) =~ "synthetic payload policy")
      assert_receive {:dispatch, ^port, _}
      assert Task.await(task) == :ok
    end
  end

  test "logical alias, selected model and provider-reported model remain distinct", %{
    aikido: instance
  } do
    reported = "synthetic-serving-revision"
    body = success_body() |> Jason.decode!() |> Map.put("model", reported) |> Jason.encode!()
    {url, port, task} = fixture(200, body)
    config = %{name: "fast", targets: [target(:a, url)]}
    assert {:ok, response} = Proxy.generate_text(config, "hello", instance: instance)

    assert %{proxy_name: "fast", selected_model: "gpt-4o-mini", response_model: ^reported} =
             response.message.metadata.aikido_proxy

    assert response.model == reported
    assert_receive {:dispatch, ^port, _}
    Task.await(task)
  end

  test "authentication failure retains native diagnostics and no hidden retry", %{
    aikido: instance
  } do
    {url, port, task} =
      fixture(
        401,
        Jason.encode!(%{error: %{message: "secret-must-not-leak", type: "authentication_error"}})
      )

    config = %{targets: [target(:a, url), target(:b, url)], policy: %{max_attempts: 2}}

    assert {:error, %Proxy.Errors.RequestFailed{result: :failed} = error} =
             Proxy.generate_text(config, "hello", instance: instance)

    assert inspect(error, limit: :infinity) =~ "secret-must-not-leak"
    assert error.cause
    assert_receive {:dispatch, ^port, _}
    assert Task.await(task) == :ok
  end

  test "standalone inline credentials bypass the resolver without entering configuration", %{
    aikido: instance
  } do
    {url, port, task} = fixture(200, success_body())
    config = %{targets: [target(:a, url)]}

    assert {:ok, _} =
             Proxy.generate_text(config, "hello",
               instance: instance,
               inline_credentials: %{a: [api_key: "synthetic-inline"]},
               scope: %{context: %{shared: %{observer: self()}}}
             )

    refute_receive {:resolved, _, _, _}
    assert_receive {:dispatch, ^port, request}
    assert request =~ "Bearer synthetic-inline"
    refute inspect(config) =~ "synthetic-inline"
    assert Task.await(task) == :ok
  end

  test "an expired original deadline dispatches no socket request", %{aikido: instance} do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
    {:ok, port} = :inet.port(listener)
    on_exit(fn -> :gen_tcp.close(listener) end)
    config = %{targets: [target(:a, "http://127.0.0.1:#{port}/v1")], policy: %{max_attempts: 5}}

    assert {:error, %Proxy.Errors.RequestFailed{result: :expired}} =
             Proxy.generate_text(config, "hello",
               instance: instance,
               deadline_at: System.system_time(:millisecond) - 1
             )

    assert {:error, :timeout} = :gen_tcp.accept(listener, 0)
  end

  test "removed resolver retains its diagnostic cause without dispatch", %{aikido: instance} do
    model =
      target(:a, "http://127.0.0.1:1/v1")
      |> put_in([:credentials, :resolver], RemovedResolver)

    assert {:error, %Proxy.Errors.RequestFailed{failure_kind: :resolver_failed} = error} =
             Proxy.generate_text(%{targets: [model]}, "hello", instance: instance)

    assert Exception.message(error) =~ "RemovedResolver"
  end

  test "inline authentication stays outside state, snapshots, signals, descriptors and normalized telemetry",
       %{aikido: instance} do
    observer = self()
    handler = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach_many(
        handler,
        [
          [:aikido, :agent_server, :directive, :start],
          [:aikido, :agent_server, :signal, :stop],
          [:req_llm, :request, :start],
          [:req_llm, :request, :stop]
        ],
        fn event, _, metadata, receiver ->
          send(receiver, {:observed_proxy_metadata, event, metadata})
        end,
        observer
      )

    on_exit(fn -> :telemetry.detach(handler) end)
    transport_handler = {__MODULE__, :transport, make_ref()}

    :ok =
      :telemetry.attach(
        transport_handler,
        [:finch, :request, :start],
        fn _, _, metadata, receiver ->
          exposed? =
            Enum.any?(metadata.request.headers, fn {key, value} ->
              String.downcase(key) == "authorization" &&
                value == "Bearer synthetic-inline-boundary"
            end)

          if exposed?, do: send(receiver, :native_transport_contains_authentication)
        end,
        observer
      )

    on_exit(fn -> :telemetry.detach(transport_handler) end)
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
    {:ok, port} = :inet.port(listener)
    on_exit(fn -> :gen_tcp.close(listener) end)
    body = success_body()

    socket =
      Task.async(fn ->
        {:ok, connection} = :gen_tcp.accept(listener, 15_000)
        {:ok, request} = :gen_tcp.recv(connection, 0, 15_000)
        send(observer, {:inline_dispatched, self(), request})

        receive do
          :respond -> :ok
        end

        :ok =
          :gen_tcp.send(
            connection,
            "HTTP/1.1 200 OK\r\ncontent-type: application/json\r\ncontent-length: #{byte_size(body)}\r\nconnection: close\r\n\r\n#{body}"
          )

        :gen_tcp.close(connection)
      end)

    config = %{
      targets: [Map.put(target(:a, "http://127.0.0.1:#{port}/v1"), :capabilities, [:tools])]
    }

    tool =
      ReqLLM.Tool.new!(
        name: "private_callback",
        description: "Synthetic native tool description",
        parameter_schema: [],
        callback: fn _ ->
          send(observer, :must_not_execute)
          {:error, :not_executable_in_proxy}
        end
      )

    owner =
      Task.async(fn ->
        Proxy.generate_text(config, "hello",
          instance: instance,
          inline_credentials: %{a: [api_key: "synthetic-inline-boundary"]},
          tools: [tool]
        )
      end)

    assert_receive {:inline_dispatched, socket_pid, wire}, 15_000
    assert wire =~ "Bearer synthetic-inline-boundary"
    [{_, request}] = Aikido.Durable.members(Aikido.durable_supervisor_name(instance))
    assert {:ok, state} = Aikido.AgentServer.state(request, &{:ok, &1.agent.state.state})
    refute inspect(state, limit: :infinity) =~ "synthetic-inline-boundary"
    refute contains_function?(state)
    snapshot = Proxy.RequestAgent.externalize(state)
    refute inspect(snapshot, limit: :infinity) =~ "synthetic-inline-boundary"
    restored = Proxy.RequestAgent.reinstate(snapshot)
    assert restored.request.status == :terminal
    assert restored.request.unknown_dispatches == 1

    assert {:ok, subscription} =
             Aikido.AgentServer.subscribe(request, "ai.proxy.**", fn _, event -> {:ok, event} end,
               once: true
             )

    send(socket_pid, :respond)
    assert_receive {:aikido_subscription, ^subscription, %{result: {:ok, event}}}, 5_000
    refute inspect(event, limit: :infinity) =~ "synthetic-inline-boundary"
    refute contains_function?(event)
    assert {:ok, response} = Task.await(owner)
    refute inspect(response, limit: :infinity) =~ "synthetic-inline-boundary"
    assert [returned_tool] = response.context.tools
    assert is_function(returned_tool.callback, 1)
    refute_receive :must_not_execute
    assert :ok = Task.await(socket)
    assert_receive :native_transport_contains_authentication
    metadata = drain_metadata([])

    assert Enum.any?(
             metadata,
             &match?(
               {[:aikido, :agent_server, :directive, :start],
                %{directive: %Proxy.Directives.Attempt{}}},
               &1
             )
           )

    assert Enum.any?(metadata, &match?({[:req_llm, :request, :start], _}, &1))
    refute inspect(metadata, limit: :infinity) =~ "synthetic-inline-boundary"
    refute contains_function?(metadata)
  end

  test "invalid and uncertain HTTP failures stop before a configured backup", %{aikido: instance} do
    for {status, kind} <- [{400, :invalid_request}, {500, :uncertain}] do
      {primary, primary_port, primary_task} =
        fixture(status, ~s({"error":{"message":"withheld","type":"synthetic_error"}}))

      {backup, backup_port, backup_task} = fixture(200, success_body())
      config = %{targets: [target(:a, primary), target(:b, backup)], policy: %{max_attempts: 2}}

      assert {:error, %Proxy.Errors.RequestFailed{failure_kind: ^kind}} =
               Proxy.generate_text(config, "hello", instance: instance)

      assert_receive {:dispatch, ^primary_port, _}
      refute_receive {:dispatch, ^backup_port, _}
      Task.await(primary_task)
      Task.shutdown(backup_task, :brutal_kill)
    end
  end

  test "pinned target options override common generation options", %{aikido: instance} do
    {url, port, task} = fixture(200, success_body())
    selected = target(:a, url) |> Map.update!(:options, &Keyword.put(&1, :max_tokens, 64))

    assert {:ok, _} =
             Proxy.generate_text(%{targets: [selected]}, "hello",
               instance: instance,
               temperature: 0.9
             )

    assert_receive {:dispatch, ^port, wire}
    assert wire =~ ~s("max_output_tokens":64)
    refute wire =~ ~s("max_output_tokens":128)
    Task.await(task)

    assert {:error, %Proxy.Errors.Configuration{reason: :invalid_options}} =
             Proxy.generate_text(%{targets: [selected]}, "hello",
               instance: instance,
               base_url: "http://127.0.0.1:1"
             )
  end

  defp contains_function?(value) when is_function(value), do: true

  defp contains_function?(value) when is_map(value),
    do: Enum.any?(Map.to_list(value), &contains_function?/1)

  defp contains_function?(value) when is_list(value), do: Enum.any?(value, &contains_function?/1)

  defp contains_function?(value) when is_tuple(value),
    do: value |> Tuple.to_list() |> Enum.any?(&contains_function?/1)

  defp contains_function?(_), do: false

  defp drain_metadata(acc) do
    receive do
      {:observed_proxy_metadata, event, metadata} -> drain_metadata([{event, metadata} | acc])
    after
      0 -> acc
    end
  end
end
