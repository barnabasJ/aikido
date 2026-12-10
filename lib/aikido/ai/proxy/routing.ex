defmodule Aikido.AI.Proxy.Routing do
  @moduledoc """
  Pure proxy decisions with explicit time and normalized observations.

  Reservations precede dispatch. Effects contain identities only; the worker reads
  the pinned target and resolves its reference after the action adopts this state.
  An accepted result retires its reservation before planning another. Repeated or
  stale results cannot alter usage or create effects. No transition reads a clock.
  """
  alias Aikido.AI.Proxy.{Config, Failure, Outcome, RequestState}

  @doc "Initialize the secret-free state for a validated configuration."
  def initial(%Config{} = config, request_id, deadline_at) do
    %RequestState{
      config_id: Config.identity(config),
      request_id: request_id,
      deadline_at: deadline_at,
      remaining: config.policy.max_attempts,
      remaining_targets: target_ids(config.targets)
    }
  end

  @doc "Select the first enabled, compatible candidate whose cooldown has ended."
  def select([], _now), do: :none

  def select([{id, enabled, compatible, cutoff} | rest], now) do
    if eligible?(enabled, compatible, cutoff, now), do: {:ok, id}, else: select(rest, now)
  end

  @doc "Eligibility is explicit capability evidence plus an elapsed observed cooldown."
  def eligible?(true, true, cutoff, now), do: cutoff <= now
  def eligible?(_, _, _, _), do: false

  @doc "Reserve at most one unit; commitment and terminal status prohibit further work."
  def reserve(_remaining, true, _terminal, _deadline, _now), do: {:error, :committed}
  def reserve(_remaining, _committed, true, _deadline, _now), do: {:error, :terminal}

  def reserve(_remaining, _committed, _terminal, deadline, now) when now >= deadline,
    do: {:error, :expired}

  def reserve(remaining, false, false, _deadline, _now) when remaining > 0,
    do: {:ok, remaining - 1}

  def reserve(_, _, _, _, _), do: {:error, :exhausted}

  @doc "Bound a requested wait by the original deadline and never return a negative delay."
  def wait_delay(cutoff, now, deadline), do: max(0, min(cutoff, deadline) - now)

  @doc "An observation can only strengthen a capacity group's absolute cutoff."
  def merge_cutoff(previous, observed) when observed > previous, do: observed
  def merge_cutoff(previous, _observed), do: previous

  @doc "Prefer the current rate-limited target when its delay is short or no alternative is ready, within budget and deadline."
  def retry_current_target?(remaining, cutoff, deadline, threshold, now, fallback_ready?) do
    remaining > 0 && cutoff < deadline && (cutoff - now <= threshold || !fallback_ready?)
  end

  @doc "Apply one event and return state plus data effect descriptions."
  def transition(config, state, event, now) do
    if Config.identity(config) == state.config_id,
      do: do_transition(config, state, event, now),
      else: {:error, :configuration_changed}
  end

  defp do_transition(_config, %{status: :terminal} = state, _event, _now), do: {:ok, state, []}

  defp do_transition(_config, %{deadline_at: deadline} = state, _event, now) when now >= deadline,
    do: finish(state, :expired)

  defp do_transition(_config, state, :cancel, _now), do: finish(state, :cancelled)

  defp do_transition(_config, %{wait_until: cutoff} = state, :advance, now)
       when is_integer(cutoff) and now < cutoff, do: {:ok, state, []}

  defp do_transition(config, %{pending: nil} = state, :advance, now),
    do: plan_attempt(config, state, now)

  defp do_transition(
         _config,
         %{pending: {attempt, target}} = state,
         {:commit, request_id, attempt, target},
         _now
       )
       when state.request_id == request_id do
    {:ok, %{state | committed?: true}, []}
  end

  defp do_transition(
         config,
         %{pending: {attempt, target}} = state,
         %Outcome{request_id: request_id, attempt: attempt, target_id: target} = outcome,
         now
       )
       when state.request_id == request_id do
    state = accept_outcome(config, state, outcome)

    cond do
      outcome.kind == :success -> finish(state, :success)
      state.committed? -> finish(state, :partial_output)
      outcome.kind == :rate_limited -> plan_rate_limit(config, state, outcome, now)
      Failure.replay?(outcome.kind) -> plan_attempt(config, state, now)
      true -> finish(state, :failed)
    end
  end

  defp do_transition(_config, state, _event, _now), do: {:ok, state, []}

  defp plan_rate_limit(config, state, outcome, now) do
    key = group(find_target(config.targets, outcome.target_id))
    observed = outcome.cooldown_until || now + config.policy.rate_limit_backoff_ms
    cutoff = merge_cutoff(Map.get(state.cooldowns, key, -1), observed)
    state = %{state | cooldowns: Map.put(state.cooldowns, key, cutoff)}

    fallback_ready? = select(candidates(config, state), now) != :none

    if retry_current_target?(
         state.remaining,
         cutoff,
         state.deadline_at,
         config.policy.rate_limit_fallback_after_ms,
         now,
         fallback_ready?
       ) do
      retry_current(config, state, outcome.target_id, cutoff, now)
    else
      plan_attempt(config, state, now)
    end
  end

  defp retry_current(config, state, target, cutoff, now) do
    state = %{state | remaining_targets: [target | state.remaining_targets]}

    if cutoff <= now do
      plan_attempt(config, state, now)
    else
      {:ok, %{state | wait_until: cutoff}, [{:wait, state.request_id, cutoff}]}
    end
  end

  defp plan_attempt(config, state, now) do
    case reserve(state.remaining, state.committed?, false, state.deadline_at, now) do
      {:ok, remaining} -> select_attempt(config, state, remaining, now)
      {:error, :committed} -> finish(state, :partial_output)
      {:error, reason} -> finish(state, reason)
    end
  end

  defp select_attempt(config, state, remaining, now) do
    case select(candidates(config, state), now) do
      {:ok, target} -> reserve_target(state, remaining, target, now)
      :none -> plan_wait(config, state, now)
    end
  end

  defp reserve_target(state, remaining, target, now) do
    attempt = state.reservations + 1

    next = %{
      state
      | remaining: remaining,
        reservations: attempt,
        pending: {attempt, target},
        reserved_at: now,
        wait_until: nil,
        status: :attempting,
        remaining_targets: remove_through(state.remaining_targets, target)
    }

    {:ok, next, [{:attempt, state.request_id, attempt, target, state.deadline_at}]}
  end

  defp plan_wait(config, state, now) do
    case earliest_wait(candidates(config, state), now, state.deadline_at, nil) do
      nil -> finish(state, :no_target)
      cutoff -> {:ok, %{state | wait_until: cutoff}, [{:wait, state.request_id, cutoff}]}
    end
  end

  defp earliest_wait([], _now, _deadline, earliest), do: earliest

  defp earliest_wait([{_, true, true, cutoff} | rest], now, deadline, earliest)
       when cutoff > now and cutoff < deadline do
    earliest_wait(
      rest,
      now,
      deadline,
      if(is_nil(earliest), do: cutoff, else: min(cutoff, earliest))
    )
  end

  defp earliest_wait([_ | rest], now, deadline, earliest),
    do: earliest_wait(rest, now, deadline, earliest)

  defp candidates(config, state),
    do:
      build_candidates(
        state.remaining_targets,
        config.targets,
        config.required_capabilities,
        state.cooldowns
      )

  defp build_candidates([], _, _, _), do: []

  defp build_candidates([id | rest], targets, required, cooldowns) do
    remaining = build_candidates(rest, targets, required, cooldowns)

    case find_target(targets, id) do
      nil ->
        remaining

      target ->
        [
          {id, target.enabled?, supports?(required, target.capabilities),
           Map.get(cooldowns, group(target), -1)}
          | remaining
        ]
    end
  end

  defp supports?([], _), do: true

  defp supports?([capability | rest], evidence),
    do: contains?(evidence, capability) && supports?(rest, evidence)

  defp contains?([], _), do: false
  defp contains?([item | _], item), do: true
  defp contains?([_ | rest], item), do: contains?(rest, item)

  defp find_target([], _), do: nil
  defp find_target([%{id: id} = target | _], id), do: target
  defp find_target([_ | rest], id), do: find_target(rest, id)

  defp target_ids([]), do: []
  defp target_ids([%{id: id} | rest]), do: [id | target_ids(rest)]

  defp remove_through([id | rest], id), do: rest
  defp remove_through([_ | rest], id), do: remove_through(rest, id)
  defp remove_through([], _id), do: []

  defp accept_outcome(config, state, outcome) do
    target = find_target(config.targets, outcome.target_id)
    cutoff = outcome.cooldown_until || if(outcome.kind == :quota_exhausted, do: state.deadline_at)

    cooldowns =
      if is_integer(cutoff) do
        key = group(target)
        Map.put(state.cooldowns, key, merge_cutoff(Map.get(state.cooldowns, key, -1), cutoff))
      else
        state.cooldowns
      end

    %{
      state
      | pending: nil,
        status: :ready,
        cooldowns: cooldowns,
        last_outcome: outcome,
        dispatches: state.dispatches + if(outcome.dispatched? == true, do: 1, else: 0),
        unknown_dispatches:
          state.unknown_dispatches + if(is_nil(outcome.dispatched?), do: 1, else: 0),
        usage: if(is_map(outcome.usage), do: state.usage ++ [outcome.usage], else: state.usage)
    }
  end

  defp group(%{capacity_group: nil, id: id}), do: {:target, id}
  defp group(%{capacity_group: group}), do: {:group, group}

  defp finish(state, result) do
    unknown = state.unknown_dispatches + if(is_nil(state.pending), do: 0, else: 1)

    {:ok, %{state | status: :terminal, result: result, pending: nil, unknown_dispatches: unknown},
     [{:finish, result}]}
  end
end
