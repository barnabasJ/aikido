defmodule Aikido.AI.Proxy.TransitionLawsTest do
  use ExUnit.Case, async: true
  use Lynx.Case
  alias Aikido.AI.Proxy.{Config, CredentialReference, Policy, Target, Routing, Outcome}

  def configuration(budget \\ 2) do
    %Config{
      targets: [
        %Target{
          id: :a,
          model: "openai:synthetic",
          credentials: %CredentialReference{
            resolver: Aikido.AI.Proxy.CredentialResolver,
            reference: %{id: "synthetic"}
          }
        },
        %Target{
          id: :b,
          model: "openai:synthetic",
          credentials: %CredentialReference{
            resolver: Aikido.AI.Proxy.CredentialResolver,
            reference: %{id: "backup"}
          }
        }
      ],
      policy: %Policy{max_attempts: budget}
    }
  end

  def terminal_state(result) do
    %{Routing.initial(configuration(), "r", 100) | status: :terminal, result: result}
  end

  def committed_result(kind) do
    config = configuration()
    {:ok, first, _} = Routing.transition(config, Routing.initial(config, "r", 100), :advance, 0)
    {:ok, committed, _} = Routing.transition(config, first, {:commit, "r", 1, :a}, 0)
    outcome = %Outcome{request_id: "r", attempt: 1, target_id: :a, kind: kind, dispatched?: true}
    {:ok, next, effects} = Routing.transition(config, committed, outcome, 1)

    next.committed? && next.status == :terminal && next.pending == nil &&
      next.reservations == 1 &&
      effects == [{:finish, if(kind == :success, do: :success, else: :partial_output)}]
  end

  def stale_result(kind) do
    config = configuration()
    {:ok, first, _} = Routing.transition(config, Routing.initial(config, "r", 100), :advance, 0)

    event = %Outcome{
      request_id: "old",
      attempt: 1,
      target_id: :a,
      kind: kind,
      dispatched?: true,
      usage: %{input_tokens: 3}
    }

    Routing.transition(config, first, event, 1) === {:ok, first, []}
  end

  def first_reservation_conserves_budget(budget) do
    config = configuration(budget)
    initial = Routing.initial(config, "r", 100)

    case Routing.transition(config, initial, :advance, 0) do
      {:ok, next, [{:attempt, "r", 1, :a, 100}]} ->
        next.remaining == budget - 1 && next.reservations == 1 &&
          next.remaining + next.reservations == budget && next.deadline_at == 100

      _ ->
        false
    end
  end

  def replay_result(kind) do
    config = configuration()
    {:ok, first, _} = Routing.transition(config, Routing.initial(config, "r", 100), :advance, 0)
    event = %Outcome{request_id: "r", attempt: 1, target_id: :a, kind: kind, dispatched?: true}
    {:ok, next, effects} = Routing.transition(config, first, event, 1)
    {next.status, next.result, next.reservations, effects}
  end

  def duplicate_result(kind) do
    config = configuration()
    {:ok, first, _} = Routing.transition(config, Routing.initial(config, "r", 100), :advance, 0)

    event = %Outcome{
      request_id: "r",
      attempt: 1,
      target_id: :a,
      kind: kind,
      dispatched?: true,
      usage: %{input_tokens: 3}
    }

    {:ok, next, _} = Routing.transition(config, first, event, 1)

    Routing.transition(config, next, event, 2) === {:ok, next, []} &&
      next.usage == [%{input_tokens: 3}]
  end

  def deadline_result(event) do
    config = configuration()
    {:ok, first, _} = Routing.transition(config, Routing.initial(config, "r", 100), :advance, 0)
    {:ok, expired, effects} = Routing.transition(config, first, event, 100)

    expired.deadline_at == 100 && expired.reservations == 1 && expired.pending == nil &&
      effects == [{:finish, :expired}] &&
      Routing.transition(config, expired, :advance, 101) === {:ok, expired, []}
  end

  def shared_cooldown_result do
    config = configuration()
    [a, b] = config.targets
    config = %{config | targets: [%{a | capacity_group: :shared}, %{b | capacity_group: :shared}]}
    {:ok, first, _} = Routing.transition(config, Routing.initial(config, "r", 100), :advance, 0)

    event = %Outcome{
      request_id: "r",
      attempt: 1,
      target_id: :a,
      kind: :rate_limited,
      cooldown_until: 50
    }

    {:ok, waiting, effects} = Routing.transition(config, first, event, 1)
    {:ok, resumed, resumed_effects} = Routing.transition(config, waiting, :advance, 50)

    effects == [{:wait, "r", 50}] && waiting.cooldowns == %{{:group, :shared} => 50} &&
      Routing.transition(config, waiting, :advance, 49) === {:ok, waiting, []} &&
      resumed_effects == [{:attempt, "r", 2, :a, 100}] && resumed.deadline_at == 100
  end

  test "reachable duplicate, cooldown and replay examples" do
    assert duplicate_result(:rate_limited)
    assert shared_cooldown_result()
    assert replay_result(:uncertain) == {:terminal, :failed, 1, [{:finish, :failed}]}
    assert replay_result(:authentication) == {:terminal, :failed, 1, [{:finish, :failed}]}
    assert replay_result(:rate_limited) == {:attempting, nil, 2, [{:attempt, "r", 2, :b, 100}]}
    assert replay_result(:quota_exhausted) == {:attempting, nil, 2, [{:attempt, "r", 2, :b, 100}]}
  end

  @tag timeout: 180_000
  laws "production transitions", options: [maxHeartbeats: 4_000_000, maxRecDepth: 8192] do
    postlude("lean")

    law terminal_transition_is_inert(event, result),
      requires:
        result in [
          :success,
          :cancelled,
          :expired,
          :exhausted,
          :no_target,
          :failed,
          :partial_output
        ],
      ensures:
        Routing.transition(configuration(), terminal_state(result), event, 0) ===
          {:ok, terminal_state(result), []},
      proof: ~LEAN"""
      cases result <;> simp [«terminal_transition_is_inert:requires/2»] at requires
      rename_i name
      have alternatives : name = "success" ∨ name = "cancelled" ∨ name = "expired" ∨ name = "exhausted" ∨
        name = "no_target" ∨ name = "failed" ∨ name = "partial_output" := by
        by_cases a : name = "success" <;> simp_all
        by_cases a : name = "cancelled" <;> simp_all
        by_cases a : name = "expired" <;> simp_all
        by_cases a : name = "exhausted" <;> simp_all
        by_cases a : name = "no_target" <;> simp_all
        by_cases a : name = "failed" <;> simp_all
      rcases alternatives with rfl | rfl | rfl | rfl | rfl | rfl | rfl
      all_goals rfl
      """

    law committed_outcomes_cannot_fallback(kind),
      requires:
        kind in [
          :rate_limited,
          :quota_exhausted,
          :authentication,
          :invalid_request,
          :uncertain,
          :resolver_failed,
          :stream_failed,
          :success
        ],
      ensures: committed_result(kind),
      proof: ~LEAN"""
      set_option maxRecDepth 8192 in
      cases kind <;> simp [«committed_outcomes_cannot_fallback:requires/1»] at requires
      rename_i name
      have alternatives : name = "rate_limited" ∨ name = "quota_exhausted" ∨ name = "authentication" ∨
          name = "invalid_request" ∨ name = "uncertain" ∨ name = "resolver_failed" ∨ name = "stream_failed" ∨ name = "success" := by
        by_cases a : name = "rate_limited" <;> simp_all
        by_cases a : name = "quota_exhausted" <;> simp_all
        by_cases a : name = "authentication" <;> simp_all
        by_cases a : name = "invalid_request" <;> simp_all
        by_cases a : name = "uncertain" <;> simp_all
        by_cases a : name = "resolver_failed" <;> simp_all
        by_cases a : name = "stream_failed" <;> simp_all
      rcases alternatives with rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl
      all_goals
        rfl
      """

    law duplicate_outcomes_cannot_count_or_dispatch(kind),
      requires:
        kind in [
          :success,
          :rate_limited,
          :quota_exhausted,
          :authentication,
          :invalid_request,
          :uncertain,
          :resolver_failed,
          :stream_failed
        ],
      ensures: duplicate_result(kind),
      proof: ~LEAN"""
      cases kind <;> simp [«duplicate_outcomes_cannot_count_or_dispatch:requires/1»] at requires
      rename_i name
      have alternatives : name = "success" ∨ name = "rate_limited" ∨ name = "quota_exhausted" ∨ name = "authentication" ∨
          name = "invalid_request" ∨ name = "uncertain" ∨ name = "resolver_failed" ∨ name = "stream_failed" := by
        by_cases a : name = "success" <;> simp_all
        by_cases a : name = "rate_limited" <;> simp_all
        by_cases a : name = "quota_exhausted" <;> simp_all
        by_cases a : name = "authentication" <;> simp_all
        by_cases a : name = "invalid_request" <;> simp_all
        by_cases a : name = "uncertain" <;> simp_all
        by_cases a : name = "resolver_failed" <;> simp_all
      rcases alternatives with rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl
      all_goals rfl
      """

    law stale_outcomes_cannot_count_or_dispatch(kind),
      ensures: stale_result(kind),
      proof: ~LEAN"""
      set_option maxRecDepth 8192 in
      rfl
      """

    law initial_budget_is_conserved(budget),
      requires: is_integer(budget) and budget > 0,
      ensures: first_reservation_conserves_budget(budget),
      proof: ~LEAN"""
      set_option maxRecDepth 8192 in
      set_option maxHeartbeats 4000000 in
      cases budget <;> simp [«initial_budget_is_conserved:requires/1»] at requires
      rename_i n
      simp (config := { maxSteps := 1000000 }) [Erlang.erlang.«=:=/2», Erlang.erlang.«==/2», lynx_literal_n3neq3kd, Erlang.maps.«update/3», Lynx.Term.mapPut, Lynx.Term.getMapKeys, «initial_budget_is_conserved:ensures/1», «first_reservation_conserves_budget/1»,
        «configuration/1», Elixir.Aikido.AI.Proxy.Routing.«initial/3»,
        Elixir.Aikido.AI.Proxy.Config.«identity/1», Elixir.Aikido.AI.Proxy.Routing.«target_ids/1»,
        Elixir.Aikido.AI.Proxy.Routing.«transition/4», Elixir.Aikido.AI.Proxy.Routing.«do_transition/4»,
        Elixir.Aikido.AI.Proxy.Routing.«plan_attempt/3», Elixir.Aikido.AI.Proxy.Routing.«select_attempt/4», Elixir.Aikido.AI.Proxy.Routing.«reserve_target/4», Elixir.Aikido.AI.Proxy.Routing.«reserve/5»,
        Elixir.Aikido.AI.Proxy.Routing.«candidates/2», Elixir.Aikido.AI.Proxy.Routing.«build_candidates/4»,
        Elixir.Aikido.AI.Proxy.Routing.«find_target/2», Elixir.Aikido.AI.Proxy.Routing.«supports?/2»,
        Elixir.Aikido.AI.Proxy.Routing.«group/1», Elixir.Aikido.AI.Proxy.Routing.«select/2»,
        Elixir.Aikido.AI.Proxy.Routing.«eligible?/4», Elixir.Aikido.AI.Proxy.Routing.«remove_through/2»,
        Elixir.Map.«get/3», Erlang.erlang.«>/2», Ordering.isGT_iff_eq_gt, Int.compare_eq_gt, requires]
      """

    law reachable_deadline_is_terminal(event),
      ensures: deadline_result(event),
      proof: ~LEAN"""
      rfl
      """
  end
end
