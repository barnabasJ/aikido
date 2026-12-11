defmodule Aikido.AI.Proxy.AgentTest.Resource do
  use Aikido.Agent

  attributes do
    attribute :metadata, :map do
      description "Application-owned receiving metadata used by native model callbacks."
      public? true
      allow_nil? false
      default %{}
    end
  end

  agent do
    name "proxy_agent"
    instance Aikido.AI.Proxy.AgentTest.Instance
    slice :ai, Aikido.AiReact.Slice
  end
end

defmodule Aikido.AI.Proxy.AgentTest do
  use AikidoTest.Case, async: false
  alias Aikido.AI.Proxy
  alias Aikido.AI.Proxy.AgentTest.Resource
  alias Aikido.ModelPreparationTest.Preparation
  @moduletag aikido_instance: Aikido.AI.Proxy.AgentTest.Instance

  defmodule Resolver do
    @behaviour Aikido.AI.Proxy.CredentialResolver
    def resolve(reference, scope, _) do
      [{_, observer, token}] = :ets.lookup(:aikido_proxy_test_credentials, reference.id)
      send(observer, {:credential_resolved, self(), scope[:actor], token})
      if reference[:hold], do: receive(do: (:release -> :ok))
      {:ok, authentication(reference, token, observer)}
    end

    defp authentication(%{native_diagnostics?: true}, token, observer) do
      plugin = fn request ->
        Req.Request.prepend_response_steps(request,
          native_resolver_diagnostic: fn {request, response} ->
            send(observer, {:resolver_req_diagnostic, request.body, response.status})
            {request, response}
          end
        )
      end

      [
        api_key: token,
        req_http_options: [plugins: [plugin]],
        on_finch_request: fn request ->
          send(observer, {:resolver_finch_diagnostic, request.body})
          request
        end
      ]
    end

    defp authentication(_, token, _), do: [api_key: token]
  end

  defmodule ComposingClient do
    @behaviour Aikido.AiReact.Client

    @impl true
    def generate_text(model, messages, options) do
      observe(model, options)
      Proxy.Client.generate_text(model, messages, with_req_plugin(options))
    end

    @impl true
    def stream_text(model, messages, options) do
      observe(model, options)
      Proxy.Client.stream_text(model, messages, with_finch_hook(options))
    end

    defp with_req_plugin(options) do
      [{_, observer, _}] = :ets.lookup(:aikido_proxy_test_credentials, "credential")

      plugin = fn request ->
        Req.Request.prepend_response_steps(request,
          native_diagnostic: fn {request, response} ->
            send(
              observer,
              {:native_req_diagnostic, request.body, response.status, request.options.retry,
               request.options.redirect}
            )

            {request, response}
          end
        )
      end

      Keyword.put(options, :req_http_options, plugins: [plugin])
    end

    defp with_finch_hook(options) do
      [{_, observer, _}] = :ets.lookup(:aikido_proxy_test_credentials, "credential")

      Keyword.put(options, :on_finch_request, fn request ->
        send(observer, {:native_finch_diagnostic, request.body})
        request
      end)
    end

    defp observe(model, options) do
      [{_, observer, _}] = :ets.lookup(:aikido_proxy_test_credentials, "credential")
      send(observer, {:composed_proxy_call, model, options[:aikido_proxy_controls]})

      if get_in(options, [
           :aikido_proxy_controls,
           :scope,
           :context,
           :aikido,
           :metadata,
           :hold_client?
         ]) do
        send(observer, {:proxy_client_waiting, self()})

        receive do
          :release -> :ok
        end
      end
    end
  end

  setup do
    :ets.new(:aikido_proxy_test_credentials, [:named_table, :public])
    :ets.insert(:aikido_proxy_test_credentials, {"credential", self(), "synthetic-before"})
    :ok
  end

  defp configuration(url, reference \\ %{id: "credential"}) do
    %{
      targets: [
        %{
          id: :a,
          model: "openai:gpt-4o-mini",
          options: [base_url: url],
          credentials: %{resolver: Resolver, reference: reference}
        }
      ]
    }
  end

  defp success_body do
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
      ],
      usage: %{input_tokens: 3, output_tokens: 1, total_tokens: 4}
    })
  end

  defp streaming_body do
    created = %{
      type: "response.created",
      response: %{id: "r", model: "gpt-4o-mini", status: "in_progress", output: []}
    }

    delta = %{
      type: "response.output_text.delta",
      item_id: "m",
      output_index: 0,
      content_index: 0,
      delta: "done"
    }

    completed = %{type: "response.completed", response: Jason.decode!(success_body())}

    Enum.map_join([created, delta, completed], fn event ->
      "event: #{event.type}\ndata: #{Jason.encode!(event)}\n\n"
    end)
  end

  defp server(count), do: server_responses(List.duplicate({200, success_body()}, count))

  defp server_responses(responses, retry_after \\ "30", content_type \\ "application/json") do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
    {:ok, port} = :inet.port(listener)
    observer = self()

    task =
      Task.async(fn ->
        for {status, body} <- responses do
          {:ok, socket} = :gen_tcp.accept(listener, 15_000)
          {:ok, request} = :gen_tcp.recv(socket, 0, 15_000)
          send(observer, {:wire_request, request})

          reset = if status == 429, do: "retry-after: #{retry_after}\r\n", else: ""

          :ok =
            :gen_tcp.send(
              socket,
              "HTTP/1.1 #{status} response\r\n#{reset}content-type: #{content_type}\r\ncontent-length: #{byte_size(body)}\r\nconnection: close\r\n\r\n#{body}"
            )

          :gen_tcp.close(socket)
        end
      end)

    on_exit(fn -> :gen_tcp.close(listener) end)
    {"http://127.0.0.1:#{port}/v1", task}
  end

  defp command(action, arguments, scope \\ []),
    do: Resource |> Ash.ActionInput.for_action(action, arguments, scope) |> Ash.run_action(scope)

  test "agent calls and durable restoration resolve a rotated token under authorized scope",
       ctx do
    {url, socket} = server(2)
    config = configuration(url)
    actor = %{id: "owner"}
    scope = [actor: actor, tenant: "organization"]

    assert {:ok, agent} =
             command(
               :start,
               %{id: unique_id(), ai: %{model: config, client: Proxy.Client}},
               scope
             )

    assert {:ok, "done"} = Aikido.AI.ask_sync(agent.pid, "first", scope)
    assert_receive {:credential_resolved, _, ^actor, "synthetic-before"}
    assert_receive {:wire_request, request}
    assert request =~ "Bearer synthetic-before"

    pool = Aikido.durable_supervisor_name(ctx.aikido)

    {key, _} =
      Enum.find(DurableServer.Supervisor.global_members(pool), fn {_, {pid, _}} ->
        pid == agent.pid
      end)

    assert {:ok, _} = command(:stop, %{agent: agent}, scope)
    assert {:ok, info} = DurableServer.Supervisor.get_server_info(pool, key)
    snapshot = Aikido.Durable.AgentServer.load_state(info.vsn, info.user_state)
    refute inspect(snapshot, limit: :infinity) =~ "synthetic-before"
    assert inspect(snapshot, limit: :infinity) =~ "credential"

    :ets.insert(:aikido_proxy_test_credentials, {"credential", self(), "synthetic-after"})
    assert {:ok, restored} = command(:start, %{id: agent.id}, scope)
    refute_receive {:credential_resolved, _, _, _}
    assert {:ok, "done"} = Aikido.AI.ask_sync(restored.pid, "second", scope)

    assert {:ok, assistants} =
             Aikido.AgentServer.state(restored.pid, fn runtime ->
               {:ok,
                Enum.filter(runtime.agent.state.ai.context.messages, &(&1.role == :assistant))}
             end)

    assert length(assistants) == 2

    for assistant <- assistants do
      assert %{provider: "openai", selected_model: "gpt-4o-mini", target_id: :a} =
               assistant.metadata.aikido_proxy
    end

    assert_receive {:credential_resolved, _, ^actor, "synthetic-after"}
    assert_receive {:wire_request, request}
    assert request =~ "Bearer synthetic-after"
    assert {:ok, _} = command(:stop, %{agent: restored}, scope)
    Task.await(socket)
  end

  test "a composing client retains receiver controls and cannot multiply proxy retries", ctx do
    body =
      Jason.encode!(%{error: %{type: "server_error", message: "synthetic uncertain failure"}})

    {url, socket} = server_responses([{500, body}])
    actor = %{id: "receiver"}
    scope = [actor: actor, tenant: "organization"]

    assert {:ok, agent} =
             command(
               :start,
               %{
                 id: unique_id(),
                 ai: %{
                   model: configuration(url),
                   client: ComposingClient,
                   options: %{model_max_retries: 3, retry_backoff_ms: 0}
                 }
               },
               scope
             )

    result = Aikido.AI.ask_sync(agent.pid, "one bounded request", scope)
    assert {:error, _} = result

    assert_receive {:composed_proxy_call, %Proxy.Config{}, controls},
                   1_000,
                   inspect(result, limit: :infinity)

    assert controls[:instance] == ctx.aikido
    assert controls[:scope][:actor] == actor
    assert controls[:scope][:tenant] == "organization"
    assert_receive {:credential_resolved, _, ^actor, "synthetic-before"}
    assert_receive {:wire_request, _}
    assert_receive {:native_req_diagnostic, body, 500, retry, false}
    assert retry in [false] || is_function(retry, 2)
    assert body =~ "one bounded request"
    refute_receive {:composed_proxy_call, _, _}
    refute_receive {:credential_resolved, _, _, _}
    assert {:ok, _} = command(:stop, %{agent: agent}, scope)
    Task.await(socket)
  end

  test "proxy credential resolution replaces duplicate outer model preparation" do
    {url, socket} = server(1)
    actor = %{id: "receiver"}
    scope = [actor: actor, tenant: "organization"]

    assert {:ok, agent} =
             command(
               :start,
               %{
                 id: unique_id(),
                 ai: %{
                   model: configuration(url),
                   client: ComposingClient,
                   options: %{model_preparation: {Preparation, :prepare}, model_max_retries: 3}
                 }
               },
               scope
             )

    assert {:ok, "done"} = Aikido.AI.ask_sync(agent.pid, "prepared references", scope)
    refute_receive {:model_preparing, _, _, _, _, _}
    assert_receive {:composed_proxy_call, %Proxy.Config{}, controls}
    assert controls[:scope][:actor] == actor
    assert_receive {:credential_resolved, _, ^actor, "synthetic-before"}
    assert_receive {:wire_request, request}
    assert request =~ "prepared references"
    assert_receive {:native_req_diagnostic, body, 200, retry, false}
    assert retry in [false] || is_function(retry, 2)
    assert body =~ "prepared references"
    assert {:ok, snapshot} = Aikido.AgentServer.state(agent.pid, &{:ok, &1.agent.state})
    refute inspect(snapshot, limit: :infinity) =~ "synthetic-before"
    assert {:ok, _} = command(:stop, %{agent: agent}, scope)
    Task.await(socket)
  end

  test "agent and client proxy input reject inline authentication before any resolution" do
    config = configuration("http://127.0.0.1:1/v1")

    assert {:error, :invalid_proxy_options} =
             Proxy.AgentConfiguration.validate(%{
               model: config,
               client: ComposingClient,
               llm_opts: [api_key: "synthetic-retained-auth"]
             })

    actor = %{id: "receiver"}
    scope = [actor: actor, tenant: "organization"]

    assert {:ok, agent} =
             command(
               :start,
               %{id: unique_id(), ai: %{model: config, client: Proxy.Client}},
               scope
             )

    inline = %{a: [api_key: "synthetic-agent-inline"]}

    assert {:error, %Proxy.Errors.Configuration{}} =
             Aikido.AI.ask_sync(
               agent.pid,
               "reject inline authentication",
               scope ++ [inline_credentials: inline]
             )

    assert {:error, %Proxy.Errors.Configuration{}} =
             Proxy.Client.generate_text(config, "reject inline adapter input",
               inline_credentials: inline
             )

    for controls <- [[inline_credentials: inline], %{inline_credentials: inline}, :invalid] do
      assert {:error, %Proxy.Errors.Configuration{}} =
               Proxy.Client.generate_text(config, "reject nested adapter input",
                 aikido_proxy_controls: controls
               )
    end

    refute_receive {:credential_resolved, _, _, _}
    assert {:ok, snapshot} = Aikido.AgentServer.state(agent.pid, &{:ok, &1.agent.state})
    refute inspect(snapshot, limit: :infinity) =~ "synthetic-agent-inline"
    assert {:ok, _} = command(:stop, %{agent: agent}, scope)
  end

  test "the original proxy deadline includes client work before the proxy is invoked" do
    config = Map.put(configuration("http://127.0.0.1:1/v1"), :policy, %{timeout_ms: 1_000})
    actor = %{id: "receiver"}
    scope = [actor: actor, tenant: "organization"]

    assert {:ok, agent} =
             command(
               :start,
               %{
                 id: unique_id(),
                 metadata: %{hold_client?: true},
                 ai: %{
                   model: config,
                   client: ComposingClient,
                   options: %{
                     model_preparation: {Preparation, :prepare},
                     model_timeout_ms: 10_000
                   }
                 }
               },
               scope
             )

    caller = Task.async(fn -> Aikido.AI.ask_sync(agent.pid, "bounded preparation", scope) end)
    assert_receive {:proxy_client_waiting, worker}, 1_000
    monitor = Process.monitor(worker)
    assert {:error, _} = Task.await(caller, 2_000)
    assert_receive {:DOWN, ^monitor, :process, ^worker, _}, 1_000
    assert_receive {:composed_proxy_call, _, _}
    refute_receive {:credential_resolved, _, _, _}
    assert {:ok, _} = command(:stop, %{agent: agent}, scope)
  end

  test "native preparation cannot change the pinned proxy targets or policy" do
    config = Proxy.Config.new!(configuration("http://127.0.0.1:1/v1"))
    altered = %{config | policy: %{config.policy | max_attempts: config.policy.max_attempts + 1}}
    request = Aikido.AiReact.Types.ModelRequest.new!(model: altered, options: [])

    assert {:error, :proxy_preparation_changed_configuration} =
             Proxy.AgentConfiguration.prepared_request(config, request, [])

    assert {:error, :proxy_requires_configured_model} =
             Proxy.AgentConfiguration.prepared_request("openai:gpt-4o-mini", request, [])
  end

  test "short header waits retry the same model with fresh authentication and truthful provenance" do
    rejected =
      Jason.encode!(%{error: %{type: "rate_limit_error", message: "synthetic short limit"}})

    {url, socket} = server_responses([{429, rejected}, {200, success_body()}], "1")
    actor = %{id: "receiver"}
    scope = [actor: actor, tenant: "organization"]

    assert {:ok, agent} =
             command(
               :start,
               %{id: unique_id(), ai: %{model: configuration(url), client: Proxy.Client}},
               scope
             )

    caller =
      Task.async(fn -> Aikido.AI.ask_sync(agent.pid, "preserve the current model", scope) end)

    assert_receive {:credential_resolved, _, ^actor, "synthetic-before"}, 5_000
    assert_receive {:wire_request, first}, 5_000
    assert first =~ "Bearer synthetic-before"
    :ets.insert(:aikido_proxy_test_credentials, {"credential", self(), "synthetic-after"})
    assert {:ok, "done"} = Task.await(caller, 5_000)
    assert_receive {:credential_resolved, _, ^actor, "synthetic-after"}
    assert_receive {:wire_request, second}
    assert second =~ "Bearer synthetic-after"

    assert {:ok, metadata} =
             Aikido.AgentServer.state(agent.pid, fn runtime ->
               message = List.last(runtime.agent.state.ai.context.messages)
               {:ok, message.metadata.aikido_proxy}
             end)

    assert %{target_id: :a, initial_target_id: :a, attempt: 2, retried?: true, fallback?: false} =
             metadata

    refute_receive {:credential_resolved, _, _, _}
    assert {:ok, _} = command(:stop, %{agent: agent}, scope)
    Task.await(socket)
  end

  test "streaming Retry-After retries the same target before output commitment" do
    rejected = Jason.encode!(%{error: %{type: "rate_limit_error", message: "synthetic limit"}})

    {url, socket} =
      server_responses([{429, rejected}, {200, streaming_body()}], "0", "text/event-stream")

    %{targets: [primary]} = configuration(url)
    backup = %{primary | id: :b, options: [base_url: "http://127.0.0.1:1/v1"]}

    config = %{
      targets: [primary, backup],
      policy: %{rate_limit_fallback_after_ms: 0, rate_limit_backoff_ms: 10_000}
    }

    scope = [actor: %{id: "receiver"}, tenant: "organization"]

    assert {:ok, agent} =
             command(
               :start,
               %{
                 id: unique_id(),
                 ai: %{model: config, client: Proxy.Client, options: %{streaming: true}}
               },
               scope
             )

    assert {:ok, "done"} = Aikido.AI.ask_sync(agent.pid, "streaming reset", scope)
    assert_receive {:credential_resolved, _, _, "synthetic-before"}
    assert_receive {:credential_resolved, _, _, "synthetic-before"}
    assert_receive {:wire_request, _}
    assert_receive {:wire_request, _}

    assert {:ok, metadata} =
             Aikido.AgentServer.state(agent.pid, fn runtime ->
               {:ok, List.last(runtime.agent.state.ai.context.messages).metadata.aikido_proxy}
             end)

    assert %{target_id: :a, initial_target_id: :a, attempt: 2, retried?: true, fallback?: false} =
             metadata

    refute_receive {:credential_resolved, _, _, _}
    refute_receive {:wire_request, _}
    assert {:ok, _} = command(:stop, %{agent: agent}, scope)
    Task.await(socket)
  end

  test "the direct proxy client retains native diagnostics supplied at scoped resolution" do
    for streaming? <- [false, true] do
      body = if streaming?, do: streaming_body(), else: success_body()

      content_type = if streaming?, do: "text/event-stream", else: "application/json"
      {url, socket} = server_responses([{200, body}], "30", content_type)
      config = configuration(url, %{id: "credential", native_diagnostics?: true})
      scope = [actor: %{id: "receiver"}, tenant: "organization"]

      assert {:ok, agent} =
               command(
                 :start,
                 %{
                   id: unique_id(),
                   ai: %{model: config, client: Proxy.Client, options: %{streaming: streaming?}}
                 },
                 scope
               )

      assert {:ok, "done"} = Aikido.AI.ask_sync(agent.pid, "native diagnostics", scope)
      assert_receive {:credential_resolved, _, _, "synthetic-before"}
      assert_receive {:wire_request, _}

      if streaming? do
        assert_receive {:resolver_finch_diagnostic, sent}
        assert IO.iodata_to_binary(sent) =~ "native diagnostics"
      else
        assert_receive {:resolver_req_diagnostic, sent, 200}
        assert IO.iodata_to_binary(sent) =~ "native diagnostics"
      end

      assert {:ok, snapshot} = Aikido.AgentServer.state(agent.pid, &{:ok, &1.agent.state})
      refute inspect(snapshot, limit: :infinity) =~ "synthetic-before"
      refute inspect(snapshot, limit: :infinity) =~ "#Function"
      assert {:ok, _} = command(:stop, %{agent: agent}, scope)
      Task.await(socket)
    end
  end

  test "provider pressure follows the proxy model through a composing client" do
    model = Proxy.Config.new!(configuration("http://127.0.0.1:1/v1"))

    request = %Aikido.AiReact.Directives.LLMCall{
      client: ComposingClient,
      model: model,
      context: ReqLLM.Context.new(),
      request_id: "pressure"
    }

    state = %{last_input_tokens: 123, last_input_shape: "previous target"}

    assert %{last_input_tokens: nil, last_input_shape: nil} =
             Aikido.AiReact.ProviderPressure.prepare_request(state, request)
  end

  test "owner death during resolution cancels the worker and retires the request", ctx do
    config = configuration("http://127.0.0.1:1/v1", %{id: "credential", hold: true})
    caller = Task.async(fn -> Proxy.generate_text(config, "hello", instance: ctx.aikido) end)
    assert_receive {:credential_resolved, worker, _, _}, 5_000
    worker_monitor = Process.monitor(worker)
    [{_, request}] = Aikido.Durable.members(Aikido.durable_supervisor_name(ctx.aikido))
    request_monitor = Process.monitor(request)
    Task.shutdown(caller, :brutal_kill)
    assert_receive {:DOWN, ^worker_monitor, :process, ^worker, _}, 5_000
    assert_receive {:DOWN, ^request_monitor, :process, ^request, _}, 5_000
  end

  test "native model casting rejects inline auth and closure resolvers before durable initialization" do
    config = configuration("http://127.0.0.1:1/v1")

    for target <- [
          Map.put(hd(config.targets), :api_key, "synthetic-inline"),
          Map.put(hd(config.targets), :credentials, %{resolver: fn -> :ok end, reference: %{}})
        ] do
      assert {:error, _} = Ash.Type.cast_input(Aikido.AI.Model, %{config | targets: [target]})

      assert {:error, _} =
               command(:start, %{
                 ai: %{model: %{config | targets: [target]}, client: Proxy.Client}
               })
    end
  end

  test "fallback after a completed native tool never repeats its effects or changes its call ID" do
    tool_body =
      Jason.encode!(%{
        id: "tool-response",
        model: "gpt-4o-mini",
        status: "completed",
        output: [
          %{
            type: "function_call",
            id: "function-item",
            call_id: "call-once",
            name: "test_identity",
            arguments: "{}"
          }
        ],
        usage: %{input_tokens: 3, output_tokens: 1, total_tokens: 4}
      })

    {primary, primary_task} =
      server_responses([
        {200, tool_body},
        {429, Jason.encode!(%{error: %{type: "rate_limit_error", message: "synthetic capacity"}})}
      ])

    {backup, backup_task} = server(1)
    first = hd(configuration(primary).targets) |> Map.put(:capabilities, [:tools])

    second =
      hd(configuration(backup).targets) |> Map.put(:id, :b) |> Map.put(:capabilities, [:tools])

    model = %{targets: [first, second], policy: %{max_attempts: 2}}
    actor = %{id: "owner"}
    scope = [actor: actor, tenant: "organization"]

    assert {:ok, agent} =
             command(
               :start,
               %{
                 ai: %{
                   model: model,
                   client: Proxy.Client,
                   tools: [:test_identity],
                   tool_options: [otp_app: :aikido],
                   tool_context: %{context: %{observer: self()}},
                   options: %{model_max_retries: 5}
                 }
               },
               scope
             )

    assert {:ok, "done"} = Aikido.AI.ask_sync(agent.pid, "use the tool", scope)
    assert_receive {:tool_scope, "owner", "organization"}
    refute_receive {:tool_scope, _, _}
    assert_receive {:wire_request, _initial}
    assert_receive {:wire_request, after_tool}
    assert_receive {:wire_request, fallback}
    assert after_tool =~ "call-once"
    assert fallback =~ "call-once"
    assert {:ok, _} = command(:stop, %{agent: agent}, scope)
    Task.await(primary_task)
    Task.await(backup_task)
  end

  test "weighted fallback remains sticky through context replacement and durable restoration" do
    rejected = Jason.encode!(%{error: %{type: "rate_limit_error", message: "synthetic limit"}})

    for streaming? <- [false, true] do
      body = if streaming?, do: streaming_body(), else: success_body()
      content_type = if streaming?, do: "text/event-stream", else: "application/json"

      {url, socket} =
        server_responses(
          [{429, rejected}, {200, body}, {200, body}, {200, body}],
          "30",
          content_type
        )

      :ets.insert(:aikido_proxy_test_credentials, {"standby", self(), "synthetic-standby-before"})
      [primary] = configuration(url).targets

      config = %{
        targets: [
          Map.put(primary, :weight, 1),
          %{
            primary
            | id: :b,
              model: "openai:gpt-4o",
              credentials: %{resolver: Resolver, reference: %{id: "standby"}}
          }
          |> Map.put(:weight, 0)
        ],
        policy: %{routing: :weighted_sticky, session_key: "application-thread"}
      }

      scope = [actor: %{id: "session-owner"}, tenant: "organization"]

      assert {:ok, agent} =
               command(
                 :start,
                 %{
                   id: unique_id(),
                   ai: %{model: config, client: Proxy.Client, options: %{streaming: streaming?}}
                 },
                 scope
               )

      assert {:ok, "done"} = Aikido.AI.ask_sync(agent.pid, "first", scope)
      assert_receive {:wire_request, primary_request}
      assert primary_request =~ "Bearer synthetic-before"
      assert_receive {:wire_request, fallback_request}
      assert fallback_request =~ "Bearer synthetic-standby-before"
      assert fallback_request =~ ~s("model":"gpt-4o")

      assert {:ok, affinity} =
               Aikido.AgentServer.state(agent.pid, fn runtime ->
                 {:ok, runtime.agent.state.ai.proxy_affinity}
               end)

      assert %Proxy.Affinity{target_id: "b"} = affinity

      assert {:ok, %{status: :processed}} =
               command(:replace_context, %{agent: agent, messages: []}, scope)

      assert {:ok, []} =
               Aikido.AgentServer.state(agent.pid, fn runtime ->
                 {:ok, runtime.agent.state.ai.context.messages}
               end)

      assert {:ok, _} = command(:stop, %{agent: agent}, scope)
      :ets.insert(:aikido_proxy_test_credentials, {"standby", self(), "synthetic-standby-after"})
      assert {:ok, restored} = command(:start, %{id: agent.id}, scope)

      assert {:ok, ^affinity} =
               Aikido.AgentServer.state(restored.pid, fn runtime ->
                 {:ok, runtime.agent.state.ai.proxy_affinity}
               end)

      refute_receive {:wire_request, _}
      assert {:ok, "done"} = Aikido.AI.ask_sync(restored.pid, "second", scope)
      assert_receive {:wire_request, request}
      assert request =~ "Bearer synthetic-standby-after"
      assert request =~ ~s("model":"gpt-4o")

      assert {:ok, %{target_id: :b, initial_target_id: :b, attempt: 1, fallback?: false}} =
               Aikido.AgentServer.state(restored.pid, fn runtime ->
                 {:ok, List.last(runtime.agent.state.ai.context.messages).metadata.aikido_proxy}
               end)

      assert {:ok, _} = command(:stop, %{agent: restored}, scope)
      imported = affinity |> Map.from_struct() |> Jason.encode!() |> Jason.decode!()

      assert {:ok, replacement} =
               command(
                 :start,
                 %{
                   id: unique_id(),
                   ai: %{
                     model: config,
                     client: Proxy.Client,
                     proxy_affinity: imported,
                     options: %{streaming: streaming?}
                   }
                 },
                 scope
               )

      assert {:ok, "done"} = Aikido.AI.ask_sync(replacement.pid, "imported session", scope)
      assert_receive {:wire_request, imported_request}
      assert imported_request =~ "Bearer synthetic-standby-after"
      assert imported_request =~ ~s("model":"gpt-4o")
      assert {:ok, _} = command(:stop, %{agent: replacement}, scope)
      Task.await(socket)
    end
  end
end
