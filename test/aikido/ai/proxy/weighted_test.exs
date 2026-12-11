defmodule Aikido.AI.Proxy.WeightedTest do
  use ExUnit.Case, async: true
  use ExUnitProperties
  alias Aikido.AI.Proxy.{Affinity, Config, Weighted}

  defmodule Resolver do
    @behaviour Aikido.AI.Proxy.CredentialResolver
    def resolve(_, _, _), do: {:ok, [api_key: "synthetic"]}
  end

  defp configuration do
    Config.new!(%{
      id: "route-v1",
      targets: [target(:a, 1), target(:b, 3)],
      policy: %{routing: :weighted_sticky}
    })
  end

  defp target(id, weight),
    do: %{
      id: id,
      weight: weight,
      model: "openai:gpt-4o-mini",
      credentials: %{resolver: Resolver, reference: %{account: to_string(id)}}
    }

  test "explicit tickets have exact relative shares and zero owns no tickets" do
    weights = [disabled: 0, a: 2, b: 4]
    results = Enum.map(0..5, &Weighted.choose(weights, &1))
    assert Enum.frequencies(results) == %{{:ok, :a} => 2, {:ok, :b} => 4}
    assert Weighted.choose(weights, -1) == :none
    assert Weighted.choose(weights, 6) == :none
    assert Weighted.choose([], 0) == :none
  end

  property "every positive target owns exactly its declared tickets" do
    check all(weights <- list_of(integer(0..30), min_length: 1, max_length: 8)) do
      candidates = Enum.zip(Enum.take(~w(a b c d e f g h)a, length(weights)), weights)
      total = Enum.sum(weights)
      draws = if total > 0, do: Enum.to_list(0..(total - 1)), else: []
      counts = Enum.frequencies(Enum.map(draws, &Weighted.choose(candidates, &1)))
      for {id, weight} <- candidates, do: assert(Map.get(counts, {:ok, id}, 0) == weight)
      assert Weighted.choose(candidates, total) == :none
    end
  end

  test "new sessions distribute by weight while each session is deterministic" do
    config = configuration()
    plans = for n <- 1..10_000, do: Affinity.plan(config, "thread-#{n}", nil, [])
    counts = Enum.frequencies(Enum.map(plans, fn {:ok, [id | _], _} -> id end))
    assert counts.a in 2_350..2_650
    assert counts.b in 7_350..7_650
    assert Affinity.plan(config, "thread-1", nil, []) == hd(plans)
  end

  test "successful fallback is retained and weight changes affect new assignments only" do
    config = configuration()
    {:ok, _, key} = Affinity.plan(config, "session", nil, [])
    prior = %Affinity{key: key, target_id: "a"}

    changed = %{
      config
      | targets: Enum.map(config.targets, &%{&1 | weight: if(&1.id == :a, do: 0, else: 1)})
    }

    assert {:ok, [:a, :b], ^key} = Affinity.plan(changed, "session", prior, [])
    assert {:ok, [:b, :a], ^key} = Affinity.plan(changed, "session", nil, [])
    json = prior |> Map.from_struct() |> Jason.encode!() |> Jason.decode!()
    assert {:ok, [:a, :b], ^key} = Affinity.plan(changed, "session", json, [])
  end

  test "revision, model and credential reference changes invalidate the old binding" do
    config = configuration()
    {:ok, _, key} = Affinity.plan(config, "session", nil, [])
    prior = %Affinity{key: key, target_id: "a"}

    for changed <- [
          %{config | id: "route-v2"},
          %{config | targets: Enum.map(config.targets, &%{&1 | model: "openai:gpt-4o"})},
          %{
            config
            | targets:
                Enum.map(
                  config.targets,
                  &%{&1 | credentials: %{&1.credentials | reference: %{account: "replacement"}}}
                )
          }
        ] do
      assert {:ok, _, new_key} = Affinity.plan(changed, "session", prior, [])
      refute new_key == key
    end
  end

  test "disabled and capability-incompatible targets cannot retain affinity" do
    config = configuration()
    {:ok, _, key} = Affinity.plan(config, "session", nil, [])
    prior = %Affinity{key: key, target_id: "a"}
    [a, b] = config.targets

    assert {:ok, [:b, :a], _} =
             Affinity.plan(%{config | targets: [%{a | enabled?: false}, b]}, "session", prior, [])

    configured = %{config | targets: [a, %{b | capabilities: [:tools]}]}
    {:ok, _, key} = Affinity.plan(configured, "session", nil, [])

    assert {:ok, [:b, :a], ^key} =
             Affinity.plan(configured, "session", %{prior | key: key}, [:tools])

    assert {:ok, [], _} = Affinity.plan(configured, "session", nil, [:vision])
  end

  test "zero total weight prevents new assignment but permits a prior eligible session" do
    config = configuration()
    {:ok, _, key} = Affinity.plan(config, "session", nil, [])
    config = %{config | targets: Enum.map(config.targets, &%{&1 | weight: 0})}
    assert {:ok, [], ^key} = Affinity.plan(config, "session", nil, [])

    assert {:ok, [:a, :b], ^key} =
             Affinity.plan(config, "session", %{key: key, target_id: "a"}, [])
  end

  test "a configured thread key survives changing runtime identities" do
    config = configuration()
    config = %{config | policy: %{config.policy | session_key: "application-thread"}}
    assert Affinity.plan(config, "agent-1", nil, []) == Affinity.plan(config, "agent-2", nil, [])
    assert {:ok, _, _} = Affinity.plan(config, nil, nil, [])
    assert {:error, :missing_session_key} = Affinity.plan(configuration(), nil, nil, [])

    assert {:error, :invalid_affinity} =
             Affinity.plan(configuration(), "s", %{key: "bad", token: "bad"}, [])
  end

  property "preference neither introduces targets nor changes the remaining fallback order" do
    check all(
            ids <- map(list_of(member_of(~w(a b c d)a), max_length: 12), &Enum.uniq/1),
            id <- member_of(~w(a b c d missing)a)
          ) do
      preferred = Weighted.prefer(ids, id)
      assert Enum.sort(preferred) == Enum.sort(ids)
      assert Enum.reject(preferred, &(&1 == id)) == Enum.reject(ids, &(&1 == id))
      if id in ids, do: assert(hd(preferred) == id)
    end
  end

  test "invalid weights, routing modes and missing session identities fail before dispatch" do
    for weight <- [-1, 1.5, 1_000_001] do
      assert {:error, %Aikido.AI.Proxy.Errors.Configuration{}} =
               Config.new(%{targets: [target(:a, weight)]})
    end

    assert {:error, _} = Config.new(%{targets: [target(:a, 1)], policy: %{routing: :random}})

    assert {:error, %Aikido.AI.Proxy.Errors.Configuration{reason: :missing_session_key}} =
             Aikido.AI.Proxy.generate_text(configuration(), "no session identity")
  end

  test "atom identities are not interpreted as truth values" do
    config =
      Config.new!(%{
        targets: [target(false, 1), target(:b, 0)],
        policy: %{routing: :weighted_sticky}
      })

    assert {:ok, [false, :b], key} = Affinity.plan(config, "session", nil, [])
    prior = %Affinity{key: key, target_id: "false"}

    config = %{
      config
      | targets: Enum.map(config.targets, &%{&1 | weight: if(&1.id == false, do: 0, else: 1)})
    }

    assert {:ok, [false, :b], ^key} = Affinity.plan(config, "session", prior, [])
  end

  test "ordered routing does not interpret application correlation as session affinity" do
    config = configuration()
    config = %{config | policy: %{config.policy | routing: :ordered}}

    descriptor = %{
      config: config,
      target_id: :a,
      attempt: 1,
      request_id: "r",
      correlation: %{affinity_key: "application-correlation"}
    }

    assert %{affinity_key: nil} = Aikido.AI.Proxy.Provenance.from_attempt(descriptor)
  end

  test "native target atom names survive response adoption and JSON casting exactly" do
    for id <- [:"", :" spaced identity ", :π, false] do
      config = Config.new!(%{targets: [target(id, 1)], policy: %{routing: :weighted_sticky}})
      assert {:ok, [^id], key} = Affinity.plan(config, "thread", nil, [])

      response = %ReqLLM.Response{
        id: "synthetic",
        model: "synthetic",
        context: ReqLLM.Context.new(),
        provider_meta: %{aikido_proxy: %{affinity_key: key, target_id: id}}
      }

      binding = Affinity.from_response(response)
      assert binding.target_id == Atom.to_string(id)
      imported = binding |> Map.from_struct() |> Jason.encode!() |> Jason.decode!()
      assert {:ok, [^id], ^key} = Affinity.plan(config, "thread", imported, [])
    end
  end
end
