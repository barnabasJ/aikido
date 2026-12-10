defmodule Aikido.AI.Proxy.Attempt do
  @moduledoc "One supervised credential preparation and native ReqLLM provider invocation."
  alias Aikido.AI.Proxy.{Failure, Outcome}
  alias Aikido.{AgentServer, Signal}
  require Ash.Tracer

  @doc false
  def run(d, request_pid, supervisor, scope) do
    selector = fn runtime ->
      if runtime.agent.state.state.request.status == :terminal,
        do: {:ok, runtime.agent.state.state.request.result},
        else: :skip
    end

    with {:ok, subscription} <-
           AgentServer.subscribe(request_pid, "ai.proxy.**", selector,
             once: true,
             timeout: max(1, remaining(d))
           ) do
      owner_ref = Process.monitor(d.owner)
      request_ref = Process.monitor(request_pid)
      transfer = Ash.ProcessHelpers.get_context_for_transfer(tracer: scope[:tracer])
      guardian = self()

      task =
        Task.Supervisor.async_nolink(supervisor, fn ->
          Ash.ProcessHelpers.transfer_context(transfer)

          case perform(d, request_pid, scope) do
            {:opened, response, first} ->
              send(guardian, {:aikido_proxy_opened, d.request_id, response, first})

              receive do
                :aikido_proxy_release -> :ok
              end

            result ->
              result
          end
        end)

      try do
        await(task, d, request_pid, scope, subscription, owner_ref, request_ref)
      after
        Task.shutdown(task, :brutal_kill)
        Process.demonitor(owner_ref, [:flush])
        Process.demonitor(request_ref, [:flush])
        if Process.alive?(request_pid), do: AgentServer.unsubscribe(request_pid, subscription)
      end
    end
  catch
    :exit, _ -> :ok
  end

  defp await(task, d, pid, scope, subscription, owner_ref, request_ref) do
    task_ref = task.ref
    id = d.request_id

    receive do
      {:aikido_proxy_opened, ^id, response, first} ->
        Aikido.AI.Proxy.StreamLifetime.run(
          response,
          %{d | initial_target_id: first},
          pid,
          scope,
          subscription,
          owner_ref,
          request_ref
        )

      {^task_ref, {kind, dispatched?, response, cooldown}} ->
        report(d, pid, scope, kind, dispatched?, response, cooldown)

      {:DOWN, ^task_ref, :process, _, reason} ->
        report(d, pid, scope, :uncertain, nil, {:error, reason}, nil)

      {:aikido_subscription, ^subscription, _} ->
        :ok

      {:DOWN, ^owner_ref, :process, _, _} ->
        cancel(pid, scope)
        Aikido.AI.Proxy.RequestLifecycle.stop(pid, scope)

      {:DOWN, ^request_ref, :process, _, _} ->
        :ok
    after
      remaining(d) -> cancel(pid, scope)
    end
  end

  defp perform(d, pid, scope) do
    target = Enum.find(d.config.targets, &(&1.id == d.target_id))

    with {:ok, {authentication, messages, generation, first}} <-
           prepare_input(d, target, scope),
         true <- remaining(d) > 0 && active?(pid, d) do
      d = %{d | initial_target_id: first}
      evidence_key = make_ref()

      options =
        provider_options(d, target, authentication, scope, generation)
        |> capture_response_evidence(evidence_key)

      case request(d.mode, target.model, messages, options) do
        {:ok, %ReqLLM.Response{error: error}} when not is_nil(error) ->
          {:uncertain, true, {:error, error}, nil}

        {:ok, %ReqLLM.Response{finish_reason: :error} = response} ->
          {:uncertain, true, {:error, response}, nil}

        {:ok, %ReqLLM.Response{} = response} ->
          provenance = Aikido.AI.Proxy.Provenance.from_attempt(d, response.model)

          response =
            %{
              response
              | provider_meta: Map.put(response.provider_meta, :aikido_proxy, provenance)
            }
            |> Aikido.AI.Proxy.Provenance.attach()

          {:success, true, response, nil}

        {:ok, %ReqLLM.StreamResponse{} = response} ->
          {:opened, response, first}

        {:error, error} ->
          failure_result(error, evidence_key)
      end
    else
      {:error, reason} -> {:resolver_failed, false, {:error, reason}, nil}
      false -> {:resolver_failed, false, {:error, :inactive_request}, nil}
    end
  rescue
    error -> {:uncertain, nil, {:error, error}, nil}
  catch
    kind, reason -> {:uncertain, nil, {:error, {kind, reason}}, nil}
  end

  defp request(:buffered, model, messages, options),
    do:
      ReqLLM.Generation.generate_text(model, messages, Keyword.delete(options, :on_finch_request))

  defp request(:stream, model, messages, options),
    do: ReqLLM.Generation.stream_text(model, messages, options)

  defp prepare_input(d, target, scope) do
    key = make_ref()
    send(d.owner, {:aikido_proxy_input, d.request_id, key, self(), target.id})

    receive do
      {^key, {{:inline, options}, messages, generation, first}} ->
        with {:ok, authentication} <- validate_authentication(options),
             do: {:ok, {authentication, messages, generation, first}}

      {^key, {:resolve, messages, generation, first}} ->
        with {:ok, authentication} <- resolve(target.credentials, scope, d),
             do: {:ok, {authentication, messages, generation, first}}
    after
      remaining(d) -> {:error, :expired}
    end
  end

  defp resolve(reference, scope, d) do
    Ash.Tracer.span {:custom, :aikido_proxy_credentials},
                    "aikido_proxy_credentials",
                    scope[:tracer] do
      resolve_authentication(reference, scope, d)
    end
  end

  defp resolve_authentication(reference, scope, d) do
    resolver = reference.resolver

    with true <- Code.ensure_loaded?(resolver) && function_exported?(resolver, :resolve, 3),
         {:ok, options} <-
           resolver.resolve(reference.reference, scope, deadline_at: d.deadline_at),
         {:ok, options} <- validate_authentication(options) do
      {:ok, options}
    else
      {:error, reason} -> {:error, reason}
      false -> {:error, {:invalid_resolver, resolver}}
      unexpected -> {:error, {:invalid_resolver_result, unexpected}}
    end
  rescue
    error -> {:error, error}
  catch
    kind, reason -> {:error, {kind, reason}}
  end

  defp validate_authentication(options) do
    if Keyword.keyword?(options) do
      {authentication, diagnostics} =
        Keyword.split(options, [:api_key, :access_token, :auth_mode, :chatgpt_account_id])

      with true <-
             Keyword.keys(authentication) --
               [:api_key, :access_token, :auth_mode, :chatgpt_account_id] ==
               [],
           :ok <- Aikido.AI.Proxy.RequestOptions.diagnostics(diagnostics),
           {:ok, authentication} <- select_authentication_mode(authentication) do
        {:ok, authentication ++ diagnostics}
      else
        _ -> {:error, :invalid_authentication}
      end
    else
      {:error, :invalid_authentication}
    end
  end

  defp select_authentication_mode(options) do
    cond do
      options[:auth_mode] in [nil, :api_key] && token?(options[:api_key]) ->
        {:ok, Keyword.put(options, :auth_mode, :api_key)}

      options[:auth_mode] in [nil, :oauth] && token?(options[:access_token]) ->
        {:ok, Keyword.put(options, :auth_mode, :oauth)}

      true ->
        {:error, :invalid_authentication}
    end
  end

  defp token?(value), do: is_binary(value) && byte_size(value) > 0

  defp provider_options(d, target, authentication, scope, generation) do
    {diagnostics, authentication} =
      Keyword.split(authentication, [:req_http_options, :on_finch_request])

    options =
      generation
      |> Keyword.merge(target.options)
      |> Keyword.merge(authentication)
      |> Aikido.AI.Proxy.RequestOptions.merge_diagnostics(diagnostics)

    options
    |> Keyword.put(:max_retries, 0)
    |> Keyword.put(:req_http_options, Aikido.AI.Proxy.RequestOptions.http_options(options))
    |> Keyword.put(:cache, nil)
    |> Keyword.put(:total_deadline_at, d.deadline_at)
    |> Aikido.AiReact.ModelRequestTracing.options(scope[:tracer])
  end

  defp active?(pid, d) do
    case AgentServer.state(
           pid,
           fn runtime ->
             request = runtime.agent.state.state.request
             {:ok, request.status == :attempting && request.pending == {d.attempt, d.target_id}}
           end,
           timeout: max(1, remaining(d))
         ) do
      {:ok, true} -> true
      _ -> false
    end
  end

  defp capture_response_evidence(options, key) do
    worker = self()

    plugin = fn request ->
      Req.Request.prepend_response_steps(request,
        aikido_proxy_evidence: fn {request, response} ->
          code = response_code(response.body)

          evidence =
            Failure.evidence(
              %{status: response.status, provider_code: code, headers: response.headers},
              System.system_time(:millisecond)
            )

          send(worker, {key, evidence})
          {request, response}
        end
      )
    end

    Keyword.update!(options, :req_http_options, fn http ->
      Keyword.update(http, :plugins, [plugin], &(&1 ++ [plugin]))
    end)
  end

  defp response_code(%{"error" => %{"code" => code}}), do: code
  defp response_code(_), do: nil

  defp failure_result(error, key) do
    {kind, cutoff} =
      receive do
        {^key, evidence} -> evidence
      after
        0 -> Failure.evidence(error, System.system_time(:millisecond))
      end

    dispatched =
      case error do
        %{status: status} when is_integer(status) -> true
        %{errors: [%{status: status} | _]} when is_integer(status) -> true
        _ -> nil
      end

    {kind, dispatched, {:error, error}, cutoff}
  end

  @doc false
  def report(d, pid, scope, kind, dispatched?, response, cooldown, observed_usage \\ nil) do
    usage = observed_usage || response_usage(response)

    if match?(%ReqLLM.Response{}, response),
      do: send(d.owner, {:aikido_proxy_response, d.request_id, d.attempt, d.target_id, response})

    case response do
      {:error, cause} ->
        send(d.owner, {:aikido_proxy_error, d.request_id, d.attempt, d.target_id, cause})

      _ ->
        :ok
    end

    if d.mode == :stream,
      do:
        send(
          d.owner,
          {:aikido_proxy_attempt_finished, d.request_id, d.attempt, d.target_id, response}
        )

    outcome = %Outcome{
      request_id: d.request_id,
      attempt: d.attempt,
      target_id: d.target_id,
      kind: kind,
      dispatched?: dispatched?,
      cooldown_until: cooldown,
      usage: usage,
      config_id: Aikido.AI.Proxy.Config.identity(d.config),
      correlation: d.correlation,
      reserved_at: d.reserved_at,
      finished_at: System.system_time(:millisecond),
      usage_completeness: if(is_map(usage), do: :observed, else: :unknown)
    }

    signal =
      Signal.new!("ai.proxy.attempt_result", %{
        outcome: outcome,
        now: System.system_time(:millisecond)
      })
      |> Signal.put_ctx(scope)

    AgentServer.cast(pid, signal)
    :ok
  end

  defp response_usage(%ReqLLM.Response{usage: usage}), do: usage
  defp response_usage(_), do: nil

  defp cancel(pid, scope) do
    signal =
      Signal.new!("ai.proxy.cancel", %{now: System.system_time(:millisecond)})
      |> Signal.put_ctx(scope)

    AgentServer.cast(pid, signal)
  end

  defp remaining(d), do: max(0, d.deadline_at - System.system_time(:millisecond))
end
