defmodule Aikido.AI.Proxy.RoutingTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Aikido.AI.Proxy.{Config, Outcome, Routing}

  defmodule Resolver do
    @behaviour Aikido.AI.Proxy.CredentialResolver
    def resolve(_, _, _), do: {:error, :not_used_by_pure_tests}
  end

  defp config(overrides \\ %{}) do
    Config.validate(
      Map.merge(%{targets: [target(:a), target(:b)], policy: %{max_attempts: 2}}, overrides)
    )
  end

  defp target(id),
    do: %{
      id: id,
      model: "openai:gpt-4o-mini",
      credentials: %{resolver: Resolver, reference: %{id: "synthetic"}}
    }

  test "native casting rejects invalid budgets, duplicates and nested authentication" do
    assert {:ok, _} = config()
    assert {:error, _} = config(%{policy: %{max_attempts: 0}})
    assert {:error, _} = config(%{policy: %{timeout_ms: 4_294_967_296}})
    assert {:error, _} = config(%{targets: [target(:a), target(:a)]})

    for credential <- [
          %{resolver: fn -> :ok end, reference: %{}},
          %{resolver: Resolver, reference: %{nested: %{access_token: "synthetic"}}}
        ] do
      assert {:error, _} = config(%{targets: [Map.put(target(:a), :credentials, credential)]})
    end

    for options <- [
          [headers: [{"Authorization", "synthetic"}]],
          [api_key: "synthetic"],
          [retry: true]
        ] do
      assert {:error, _} = config(%{targets: [Map.put(target(:a), :options, options)]})
    end

    assert {:error, _} =
             config(%{targets: [Map.put(target(:a), :model, "https://token@host/model")]})
  end

  test "safe fallback retires identity; duplicate and stale outcomes do nothing" do
    {:ok, config} = config()
    state = Routing.initial(config, "r", 100)

    assert {:ok, state, [{:attempt, "r", 1, :a, 100}]} =
             Routing.transition(config, state, :advance, 0)

    outcome = %Outcome{
      request_id: "r",
      attempt: 1,
      target_id: :a,
      kind: :rate_limited,
      dispatched?: true
    }

    assert {:ok, state, [{:attempt, "r", 2, :b, 100}]} =
             Routing.transition(config, state, outcome, 1)

    assert state.remaining == 0
    assert state.dispatches == 1
    assert {:ok, ^state, []} = Routing.transition(config, state, outcome, 2)
  end

  test "commitment survives errors and forbids fallback" do
    {:ok, config} = config()
    {:ok, state, _} = Routing.transition(config, Routing.initial(config, "r", 100), :advance, 0)
    {:ok, state, []} = Routing.transition(config, state, {:commit, "r", 1, :a}, 0)

    outcome = %Outcome{
      request_id: "r",
      attempt: 1,
      target_id: :a,
      kind: :rate_limited,
      dispatched?: true
    }

    assert {:ok, state, [{:finish, :partial_output}]} =
             Routing.transition(config, state, outcome, 1)

    assert state.committed?
    assert state.reservations == 1
    assert {:ok, ^state, []} = Routing.transition(config, state, :advance, 2)
  end

  test "a shared capacity group excludes a different target and stale observations cannot shorten it" do
    {:ok, config} =
      config(%{targets: Enum.map([:a, :b], &Map.put(target(&1), :capacity_group, :organization))})

    {:ok, state, _} = Routing.transition(config, Routing.initial(config, "r", 100), :advance, 0)

    outcome = %Outcome{
      request_id: "r",
      attempt: 1,
      target_id: :a,
      kind: :rate_limited,
      cooldown_until: 50
    }

    assert {:ok, state, [{:wait, "r", 50}]} = Routing.transition(config, state, outcome, 1)
    assert state.cooldowns == %{{:group, :organization} => 50}
    assert Routing.merge_cutoff(50, 20) == 50
  end

  test "short rejected rate limits wait and retry the same target within one budget" do
    {:ok, config} = config(%{policy: %{max_attempts: 3}})

    {:ok, first, _} =
      Routing.transition(config, Routing.initial(config, "r", 10_000), :advance, 0)

    outcome = %Outcome{
      request_id: "r",
      attempt: 1,
      target_id: :a,
      kind: :rate_limited,
      dispatched?: true,
      cooldown_until: 5_000
    }

    assert {:ok, waiting, [{:wait, "r", 5_000}]} = Routing.transition(config, first, outcome, 0)
    assert waiting.reservations == 1 && waiting.remaining == 2
    assert {:ok, ^waiting, []} = Routing.transition(config, waiting, outcome, 1)
    assert {:ok, ^waiting, []} = Routing.transition(config, waiting, :advance, 4_999)

    assert {:ok, retried, [{:attempt, "r", 2, :a, 10_000}]} =
             Routing.transition(config, waiting, :advance, 5_000)

    assert retried.remaining == 1 && retried.deadline_at == 10_000
  end

  test "long rate limits prefer an eligible fallback and threshold is configurable" do
    for {threshold, cutoff} <- [{5_000, 5_001}, {0, 1}] do
      {:ok, config} =
        config(%{policy: %{max_attempts: 3, rate_limit_fallback_after_ms: threshold}})

      {:ok, first, _} =
        Routing.transition(config, Routing.initial(config, "r", 10_000), :advance, 0)

      outcome = %Outcome{
        request_id: "r",
        attempt: 1,
        target_id: :a,
        kind: :rate_limited,
        dispatched?: true,
        cooldown_until: cutoff
      }

      assert {:ok, _, [{:attempt, "r", 2, :b, 10_000}]} =
               Routing.transition(config, first, outcome, 0)
    end
  end

  test "missing reset evidence uses bounded policy backoff without fabricating observed headers" do
    {:ok, config} = config(%{policy: %{max_attempts: 3}})

    {:ok, first, _} =
      Routing.transition(config, Routing.initial(config, "r", 10_000), :advance, 0)

    outcome = %Outcome{
      request_id: "r",
      attempt: 1,
      target_id: :a,
      kind: :rate_limited,
      dispatched?: true
    }

    assert {:ok, waiting, [{:wait, "r", 1_000}]} = Routing.transition(config, first, outcome, 0)
    assert waiting.last_outcome.cooldown_until == nil
    assert waiting.cooldowns[{:target, :a}] == 1_000
  end

  test "without independent capacity a longer wait still stays inside the original deadline" do
    {:ok, config} =
      config(%{
        targets: Enum.map([:a, :b], &Map.put(target(&1), :capacity_group, :shared)),
        policy: %{max_attempts: 2}
      })

    {:ok, first, _} =
      Routing.transition(config, Routing.initial(config, "r", 10_000), :advance, 0)

    outcome = %Outcome{
      request_id: "r",
      attempt: 1,
      target_id: :a,
      kind: :rate_limited,
      dispatched?: true,
      cooldown_until: 6_000
    }

    assert {:ok, waiting, [{:wait, "r", 6_000}]} = Routing.transition(config, first, outcome, 0)

    assert {:ok, _, [{:attempt, "r", 2, :a, 10_000}]} =
             Routing.transition(config, waiting, :advance, 6_000)

    assert {:ok, expired, [{:finish, :expired}]} =
             Routing.transition(config, waiting, :advance, 10_000)

    assert expired.reservations == 1
  end

  property "ordered selection agrees with an independent index oracle" do
    check all(
            flags <- list_of(tuple({boolean(), boolean(), integer(0..100)}), max_length: 40),
            now <- integer(0..100)
          ) do
      candidates =
        flags
        |> Enum.with_index()
        |> Enum.map(fn {{enabled, compatible, cutoff}, id} ->
          {id, enabled, compatible, cutoff}
        end)

      index =
        Enum.find_index(flags, fn {enabled, compatible, cutoff} ->
          enabled && compatible && cutoff <= now
        end)

      expected = if is_nil(index), do: :none, else: {:ok, index}
      assert Routing.select(candidates, now) == expected
    end
  end

  property "all reachable event sequences conserve budget, identity and deadline" do
    check all(
            events <-
              list_of(
                member_of([
                  :advance,
                  :safe,
                  :quota,
                  :uncertain,
                  :resolver_failed,
                  :success,
                  :stale,
                  :duplicate,
                  :commit,
                  :cancel,
                  :tick
                ]),
                max_length: 60
              ),
            budget <- integer(1..100),
            target_flags <-
              list_of(tuple({boolean(), boolean(), member_of([nil, :organization, :account])}),
                max_length: 15
              )
          ) do
      ids = [:a, :b, :c, :d, :e, :f, :g, :h, :i, :j, :k, :l, :m, :n, :o, :p]

      targets =
        [{true, true, nil} | target_flags]
        |> Enum.zip(ids)
        |> Enum.map(fn {{enabled, compatible, group}, id} ->
          target(id)
          |> Map.put(:enabled?, enabled)
          |> Map.put(:capabilities, if(compatible, do: [:tools], else: []))
          |> Map.put(:capacity_group, group)
        end)

      configured_ids = Enum.map(targets, & &1.id)

      {:ok, config} =
        config(%{
          targets: targets,
          policy: %{
            max_attempts: budget,
            rate_limit_backoff_ms: 5,
            rate_limit_fallback_after_ms: 15
          },
          required_capabilities: [:tools]
        })

      assert {:ok, initial, [{:attempt, "r", 1, :a, 100}]} =
               Routing.transition(config, Routing.initial(config, "r", 100), :advance, 0)

      assert initial.reservations == 1

      Enum.reduce(events, {initial, 0, [:a]}, fn event, {before, time, attempted} ->
        now = if event == :tick, do: time + 20, else: time
        {attempt, target} = before.pending || {max(1, before.reservations), :a}
        duplicate? = event == :duplicate

        event =
          case event do
            :safe ->
              %Outcome{
                request_id: "r",
                attempt: attempt,
                target_id: target,
                kind: :rate_limited,
                dispatched?: true
              }

            :quota ->
              %Outcome{
                request_id: "r",
                attempt: attempt,
                target_id: target,
                kind: :quota_exhausted,
                dispatched?: true,
                cooldown_until: now + 10,
                usage: %{input_tokens: 3}
              }

            :uncertain ->
              %Outcome{
                request_id: "r",
                attempt: attempt,
                target_id: target,
                kind: :uncertain,
                dispatched?: nil
              }

            :resolver_failed ->
              %Outcome{
                request_id: "r",
                attempt: attempt,
                target_id: target,
                kind: :resolver_failed,
                dispatched?: false
              }

            :success ->
              %Outcome{
                request_id: "r",
                attempt: attempt,
                target_id: target,
                kind: :success,
                dispatched?: true
              }

            :commit ->
              {:commit, "r", attempt, target}

            :duplicate ->
              before.last_outcome ||
                %Outcome{request_id: "old", attempt: 1, target_id: :a, kind: :rate_limited}

            :stale ->
              %Outcome{
                request_id: "old",
                attempt: attempt,
                target_id: target,
                kind: :rate_limited
              }

            other ->
              other
          end

        assert {:ok, after_state, effects} = Routing.transition(config, before, event, now)
        assert after_state.deadline_at == 100
        assert after_state.remaining <= before.remaining
        assert after_state.remaining + after_state.reservations == budget
        assert after_state.dispatches + after_state.unknown_dispatches <= after_state.reservations
        assert length(after_state.usage) <= after_state.dispatches
        if duplicate?, do: assert(after_state.usage == before.usage)
        assert !before.committed? || after_state.committed?
        if before.status == :terminal, do: assert(effects == [])
        if before.committed?, do: refute(Enum.any?(effects, &match?({:attempt, _, _, _, _}, &1)))

        next_attempts =
          Enum.flat_map(effects, fn
            {:attempt, _, _, id, _} -> [id]
            _ -> []
          end)

        Enum.each(next_attempts, fn id ->
          if id in attempted do
            assert id == List.last(attempted)
            assert before.last_outcome.kind == :rate_limited
          end
        end)

        assert Enum.sort(
                 Enum.map(
                   attempted ++ next_attempts,
                   &Enum.find_index(configured_ids, fn id -> id == &1 end)
                 )
               ) ==
                 Enum.map(
                   attempted ++ next_attempts,
                   &Enum.find_index(configured_ids, fn id -> id == &1 end)
                 )

        Enum.each(effects, fn
          {:attempt, "r", _, id, 100} ->
            assert id in configured_ids
            selected = Enum.find(targets, &(&1.id == id))
            assert selected.enabled?
            assert :tools in selected.capabilities

            group =
              if selected.capacity_group,
                do: {:group, selected.capacity_group},
                else: {:target, id}

            assert Map.get(after_state.cooldowns, group, -1) <= now

          {:wait, "r", cutoff} ->
            assert cutoff > now && cutoff < 100

          {:finish, result} ->
            assert result in [
                     :success,
                     :cancelled,
                     :expired,
                     :exhausted,
                     :no_target,
                     :failed,
                     :partial_output
                   ]
        end)

        {after_state, now, attempted ++ next_attempts}
      end)
    end
  end

  property "native validation rejects generated invalid configurations" do
    check all(
            budget <- integer(-1000..0),
            secret_key <- member_of([:api_key, :access_token, :authorization, :client_secret]),
            value <- binary()
          ) do
      assert {:error, _} = config(%{policy: %{max_attempts: budget}})
      invalid = put_in(target(:a), [:credentials, :reference], %{nested: %{secret_key => value}})
      assert {:error, _} = config(%{targets: [invalid]})
      assert {:error, _} = config(%{targets: [target(:a), target(:a)]})
    end
  end

  test "Retry-After dates and quota codes retain explicit normalized evidence" do
    alias Aikido.AI.Proxy.Failure
    now = DateTime.to_unix(~U[2026-12-10 12:00:00Z], :millisecond)

    assert Failure.retry_after(%{"retry-after" => ["Thu, 10 Dec 2026 12:00:05 GMT"]}, now) ==
             now + 5000

    assert Failure.retry_after([{"Retry-After", "2"}], now) == now + 2000
    assert Failure.retry_after([{"Retry-After", "invalid"}], now) == nil

    assert Failure.evidence(
             %{status: 429, provider_code: "insufficient_quota", headers: %{}},
             now
           ) == {:quota_exhausted, nil}

    assert Failure.classify(500, :unknown, nil) == :uncertain
  end

  test "cross-provider compatibility retains local provenance and rejects signed reasoning" do
    {:ok, config} =
      config(%{targets: [target(:a), %{target(:b) | model: "anthropic:claude-haiku-4-5"}]})

    local = %{
      ReqLLM.Context.assistant("hello")
      | metadata: %{aikido_proxy: %{version: 1, provider: "openai"}}
    }

    assert {:ok, _} =
             Aikido.AI.Proxy.RequestCompatibility.prepare(config, ReqLLM.Context.new([local]), [])

    signed = %{
      local
      | reasoning_details: [
          %ReqLLM.Message.ReasoningDetails{signature: "synthetic-signature", provider: :anthropic}
        ]
    }

    assert {:error,
            %Aikido.AI.Proxy.Errors.Configuration{reason: :cross_provider_history_not_supported}} =
             Aikido.AI.Proxy.RequestCompatibility.prepare(
               config,
               ReqLLM.Context.new([signed]),
               []
             )

    assert {:error,
            %Aikido.AI.Proxy.Errors.Configuration{reason: :cross_provider_options_not_supported}} =
             Aikido.AI.Proxy.RequestCompatibility.prepare(config, ReqLLM.Context.new([]),
               provider_options: [reasoning: true]
             )
  end

  test "interrupting an in-flight reservation records unknown dispatch without inventing zero or counting twice" do
    {:ok, config} = config()
    {:ok, active, _} = Routing.transition(config, Routing.initial(config, "r", 100), :advance, 0)

    for {event, now, result} <- [{:cancel, 1, :cancelled}, {:advance, 100, :expired}] do
      assert {:ok, terminal, [{:finish, ^result}]} =
               Routing.transition(config, active, event, now)

      assert terminal.dispatches == 0
      assert terminal.unknown_dispatches == 1
      assert terminal.reservations == 1
      assert {:ok, ^terminal, []} = Routing.transition(config, terminal, event, now)
    end
  end
end
