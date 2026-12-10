defmodule Aikido.AI.Proxy.TerminalLawsTest do
  use ExUnit.Case, async: true
  use Lynx.Case
  alias Aikido.AI.Proxy.{Config, RequestState, Routing}

  def terminal(targets, policy, required, result) do
    config = %Config{targets: targets, policy: policy, required_capabilities: required}

    state = %RequestState{
      request_id: "r",
      deadline_at: 100,
      remaining: 0,
      config_id: Config.identity(config),
      status: :terminal,
      result: result
    }

    {config, state}
  end

  def inert?(targets, policy, required, result, event, now) do
    {config, state} = terminal(targets, policy, required, result)
    Routing.transition(config, state, event, now) === {:ok, state, []}
  end

  def committed_stop?(targets, policy, required, remaining) do
    config = %Config{targets: targets, policy: policy, required_capabilities: required}

    state = %RequestState{
      request_id: "r",
      deadline_at: 100,
      remaining: remaining,
      config_id: Config.identity(config),
      committed?: true
    }

    Routing.transition(config, state, :advance, 0) ===
      {:ok, %{state | status: :terminal, result: :partial_output}, [{:finish, :partial_output}]}
  end

  def expired_stop?(targets, policy, required, remaining, deadline, now, event) do
    config = %Config{targets: targets, policy: policy, required_capabilities: required}

    state = %RequestState{
      request_id: "r",
      deadline_at: deadline,
      remaining: remaining,
      config_id: Config.identity(config)
    }

    Routing.transition(config, state, event, now) ===
      {:ok, %{state | status: :terminal, result: :expired}, [{:finish, :expired}]}
  end

  def events?([]), do: true
  def events?([_ | rest]), do: events?(rest)
  def events?(_), do: false

  def inert_sequence?([], _targets, _policy, _required, _result, _now), do: true

  def inert_sequence?([event | rest], targets, policy, required, result, now) do
    inert?(targets, policy, required, result, event, now) &&
      inert_sequence?(rest, targets, policy, required, result, now)
  end

  laws "terminal production transition for arbitrary configuration data" do
    law terminal_is_absorbing(targets, policy, required, result, event, now),
      ensures: inert?(targets, policy, required, result, event, now),
      proof: ~LEAN"""
      simp (config := { maxSteps := 1000000 }) [Lynx.Term.getMapKeys, Erlang.erlang.«==/2», Erlang.erlang.«=:=/2», «terminal_is_absorbing:ensures/6», «inert?/6», «terminal/4»,
        Elixir.Aikido.AI.Proxy.Config.«identity/1»,
        Elixir.Aikido.AI.Proxy.Routing.«transition/4»,
        Elixir.Aikido.AI.Proxy.Routing.«do_transition/4»]
      """

    law terminal_sequences_are_inert(events, targets, policy, required, result, now),
      requires: events?(events),
      ensures: inert_sequence?(events, targets, policy, required, result, now),
      proof: ~LEAN"""
      have inert (event : Lynx.Term) : «inert?/6» targets policy required result event now = .ok Lynx.Term.true := by
        simp (config := { maxSteps := 1000000 }) [Lynx.Term.getMapKeys, Erlang.erlang.«==/2», Erlang.erlang.«=:=/2», «inert?/6», «terminal/4»,
          Elixir.Aikido.AI.Proxy.Config.«identity/1», Elixir.Aikido.AI.Proxy.Routing.«transition/4»,
          Elixir.Aikido.AI.Proxy.Routing.«do_transition/4»]
      induction events using «events?/1».induct with
      | case1 => simp [«terminal_sequences_are_inert:ensures/6», «inert_sequence?/6»]
      | case2 event rest ih =>
        simp [«terminal_sequences_are_inert:requires/6», «events?/1»] at requires
        have restCanonical : rest.Canonical := by cases canonical_events; assumption
        have tail := ih restCanonical (by simp [«terminal_sequences_are_inert:requires/6», requires])
        simpa [«terminal_sequences_are_inert:ensures/6», «inert_sequence?/6», inert] using tail
      | case3 input notNil notCons =>
        simp_all [«terminal_sequences_are_inert:requires/6», «events?/1»]
      """

    law committed_advance_cannot_dispatch(targets, policy, required, remaining),
      ensures: committed_stop?(targets, policy, required, remaining),
      proof: ~LEAN"""
      simp (config := { maxSteps := 1000000 }) [Lynx.Term.getMapKeys, Lynx.Term.mapPut,
        Erlang.maps.«update/3», Erlang.erlang.«==/2», Erlang.erlang.«=:=/2»,
        «committed_advance_cannot_dispatch:ensures/4», «committed_stop?/4»,
        Elixir.Aikido.AI.Proxy.Config.«identity/1», Elixir.Aikido.AI.Proxy.Routing.«transition/4»,
        Elixir.Aikido.AI.Proxy.Routing.«do_transition/4», Elixir.Aikido.AI.Proxy.Routing.«plan_attempt/3»,
        Elixir.Aikido.AI.Proxy.Routing.«reserve/5», Elixir.Aikido.AI.Proxy.Routing.«finish/2»]
      """

    law expired_transition_cannot_dispatch(
          targets,
          policy,
          required,
          remaining,
          deadline,
          now,
          event
        ),
        requires: is_integer(deadline) and is_integer(now) and now >= deadline,
        ensures: expired_stop?(targets, policy, required, remaining, deadline, now, event),
        proof: ~LEAN"""
        cases deadline <;> simp [«expired_transition_cannot_dispatch:requires/7»] at requires
        rename_i cutoff
        cases now <;> simp at requires
        rename_i time
        simp (config := { maxSteps := 1000000 }) [Lynx.Term.getMapKeys, Lynx.Term.mapPut,
          Erlang.maps.«update/3», Erlang.erlang.«==/2», Erlang.erlang.«=:=/2»,
          «expired_transition_cannot_dispatch:ensures/7», «expired_stop?/7»,
          Elixir.Aikido.AI.Proxy.Config.«identity/1», Elixir.Aikido.AI.Proxy.Routing.«transition/4»,
          Elixir.Aikido.AI.Proxy.Routing.«do_transition/4», Elixir.Aikido.AI.Proxy.Routing.«finish/2»,
          Erlang.erlang.«>=/2», Ordering.isGE_iff_ne_lt, Int.compare_eq_lt, requires]
        """
  end
end
