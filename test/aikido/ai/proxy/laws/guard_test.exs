defmodule Aikido.AI.Proxy.GuardLawsTest do
  use ExUnit.Case, async: true
  use Lynx.Case
  alias Aikido.AI.Proxy.{Config, Routing}

  def finished?(config_data, fields, timing, event, result) do
    {deadline, now, unknown, pending, status} = timing
    config = configuration(config_data)

    state =
      fields
      |> Map.put(:config_id, Config.identity(config))
      |> Map.put(:status, status)
      |> Map.put(:deadline_at, deadline)
      |> Map.put(:unknown_dispatches, unknown)
      |> Map.put(:pending, pending)
      |> Map.put(:result, nil)

    Routing.transition(config, state, event, now) ===
      {:ok,
       %{
         state
         | status: :terminal,
           result: result,
           pending: nil,
           unknown_dispatches: unknown + if(is_nil(pending), do: 0, else: 1)
       }, [{:finish, result}]}
  end

  def configuration({id, name, targets, policy, required}) do
    %Config{id: id, name: name, targets: targets, policy: policy, required_capabilities: required}
  end

  def committed?(config_data, fields, deadline, now, request_id, attempt, target) do
    config = configuration(config_data)

    state =
      fields
      |> Map.put(:config_id, Config.identity(config))
      |> Map.put(:status, :attempting)
      |> Map.put(:deadline_at, deadline)
      |> Map.put(:request_id, request_id)
      |> Map.put(:pending, {attempt, target})
      |> Map.put(:committed?, false)

    Routing.transition(config, state, {:commit, request_id, attempt, target}, now) ===
      {:ok, %{state | committed?: true}, []}
  end

  def stale?(config_data, fields, timing, request_id, attempt, target, difference) do
    {deadline, now} = timing
    config = configuration(config_data)

    state =
      fields
      |> Map.put(:config_id, Config.identity(config))
      |> Map.put(:status, :attempting)
      |> Map.put(:deadline_at, deadline)
      |> Map.put(:request_id, request_id)
      |> Map.put(:pending, {attempt, target})

    outcome = %Aikido.AI.Proxy.Outcome{
      request_id: request_id,
      attempt: attempt + difference,
      target_id: target,
      kind: :rate_limited,
      dispatched?: true,
      usage: %{input_tokens: 3}
    }

    Routing.transition(config, state, outcome, now) === {:ok, state, []}
  end

  laws "expiry preserves arbitrary production state",
    options: [maxHeartbeats: 4_000_000, maxRecDepth: 8192] do
    law expiry_preserves_budget_and_deadline(
          id,
          name,
          targets,
          policy,
          required,
          fields,
          deadline,
          now,
          unknown,
          pending,
          status,
          event
        ),
        requires:
          is_map(fields) and is_integer(deadline) and is_integer(now) and is_integer(unknown) and
            now >= deadline and status in [:ready, :attempting],
        ensures:
          finished?(
            {id, name, targets, policy, required},
            fields,
            {deadline, now, unknown, pending, status},
            event,
            :expired
          ),
        proof: ~LEAN"""
        cases fields <;> simp [«expiry_preserves_budget_and_deadline:requires/12»] at requires
        rename_i entries
        cases deadline <;> simp at requires
        rename_i cutoff
        cases now <;> simp at requires
        rename_i time
        cases unknown <;> simp at requires
        rename_i count
        cases status <;> simp at requires
        rename_i mode
        have lookup (items : List (Lynx.Term × Lynx.Term)) (key : Lynx.Term) :
            Option.map Prod.snd (List.find? (fun entry =>
              decide (Lynx.Term.compareExact (Lynx.Term.fuel key entry.1) key entry.1 = .eq)) items) =
            Lynx.Term.mapLookup items key := by
          simp only [Lynx.Term.mapLookup, Lynx.Term.equalExact_eq_decide]
        have lookup_nil (key : Lynx.Term) : Lynx.Term.mapLookup [] key = none := rfl
        have lookup_cons (item value key : Lynx.Term) (items : List (Lynx.Term × Lynx.Term)) :
            Lynx.Term.mapLookup ((item, value) :: items) key =
            if Lynx.Term.equalExact (Lynx.Term.fuel key item) key item then some value
            else Lynx.Term.mapLookup items key := by
          simp only [Lynx.Term.mapLookup, List.find?_cons]
          split <;> simp_all
        have presence (items : List (Lynx.Term × Lynx.Term)) (key : Lynx.Term) :
            (List.find? (fun entry =>
              decide (Lynx.Term.compareExact (Lynx.Term.fuel key entry.1) key entry.1 = .eq)) items).isSome =
            (Lynx.Term.mapLookup items key).isSome := by
          simp [Lynx.Term.mapLookup, Lynx.Term.equalExact_eq_decide]
        have modes : mode = "ready" ∨ mode = "attempting" := by
          by_cases ready : mode = "ready" <;> simp_all
        rcases modes with rfl | rfl
        all_goals
          have same_nil :
              (Lynx.Term.compareExact (Lynx.Term.fuel pending (.atom "nil")) pending (.atom "nil") = .eq) ↔
                pending = .atom "nil" := by
            constructor
            · exact Lynx.Term.eq_of_canonical canonical_pending (by constructor)
            · intro equal; subst pending; rfl
          by_cases absent : pending = Lynx.Term.atom "nil"
        all_goals
            simp (config := { maxSteps := 1000000 }) [«expiry_preserves_budget_and_deadline:ensures/12», «finished?/5», «configuration/1»,
              Elixir.Aikido.AI.Proxy.Config.«identity/1», Elixir.Aikido.AI.Proxy.Routing.«transition/4»,
              Elixir.Aikido.AI.Proxy.Routing.«do_transition/4», Elixir.Aikido.AI.Proxy.Routing.«finish/2»,
              Erlang.maps.«put/3», Erlang.maps.«update/3», Lynx.Term.getMapKeys, presence, lookup, lookup_nil, lookup_cons,
              Lynx.Term.mapLookup_mapPut, absent, Erlang.erlang.«+/2», Erlang.erlang.«==/2», Erlang.erlang.«=:=/2»,
              Erlang.erlang.«>=/2», Ordering.isGE_iff_ne_lt, Int.compare_eq_lt] at requires ⊢ <;> simp_all
        """
  end

  laws "commitment preserves arbitrary production state",
    options: [maxHeartbeats: 4_000_000, maxRecDepth: 8192] do
    law commitment_changes_only_its_flag(
          id,
          name,
          targets,
          policy,
          required,
          fields,
          deadline,
          now,
          request_id,
          attempt,
          target
        ),
        requires: is_map(fields) and is_integer(deadline) and is_integer(now) and now < deadline,
        ensures:
          committed?(
            {id, name, targets, policy, required},
            fields,
            deadline,
            now,
            request_id,
            attempt,
            target
          ),
        proof: ~LEAN"""
        cases fields <;> simp [«commitment_changes_only_its_flag:requires/11»] at requires
        rename_i entries
        cases deadline <;> simp at requires
        rename_i cutoff
        cases now <;> simp at requires
        rename_i time
        have lookup (items : List (Lynx.Term × Lynx.Term)) (key : Lynx.Term) :
            Option.map Prod.snd (List.find? (fun entry =>
              decide (Lynx.Term.compareExact (Lynx.Term.fuel key entry.1) key entry.1 = .eq)) items) =
            Lynx.Term.mapLookup items key := by
          simp only [Lynx.Term.mapLookup, Lynx.Term.equalExact_eq_decide]
        have lookup_nil (key : Lynx.Term) : Lynx.Term.mapLookup [] key = none := rfl
        have lookup_cons (item value key : Lynx.Term) (items : List (Lynx.Term × Lynx.Term)) :
            Lynx.Term.mapLookup ((item, value) :: items) key =
            if Lynx.Term.equalExact (Lynx.Term.fuel key item) key item then some value
            else Lynx.Term.mapLookup items key := by
          simp only [Lynx.Term.mapLookup, List.find?_cons]
          split <;> simp_all
        have presence (items : List (Lynx.Term × Lynx.Term)) (key : Lynx.Term) :
            (List.find? (fun entry =>
              decide (Lynx.Term.compareExact (Lynx.Term.fuel key entry.1) key entry.1 = .eq)) items).isSome =
            (Lynx.Term.mapLookup items key).isSome := by
          simp [Lynx.Term.mapLookup, Lynx.Term.equalExact_eq_decide]

        have fetch (items : List (Lynx.Term × Lynx.Term)) (key : Lynx.Term) :
            Erlang.erlang.«map_get/2» key (.map items) =
            (match Lynx.Term.mapLookup items key with
              | some value => Except.ok value
              | none => Except.error (Lynx.Exception.error (.tuple #[.atom "badkey", key]))) := by
          simp only [Erlang.erlang.«map_get/2», Lynx.Term.mapLookup, Lynx.Term.equalExact_eq_decide]
          generalize selected : List.find? (fun entry => decide (Lynx.Term.compareExact (Lynx.Term.fuel key entry.1) key entry.1 = .eq)) items = found
          cases found <;> rfl

        simp (config := { maxSteps := 1000000 }) [«commitment_changes_only_its_flag:ensures/11», «committed?/7», «configuration/1»,
          Elixir.Aikido.AI.Proxy.Config.«identity/1», Elixir.Aikido.AI.Proxy.Routing.«transition/4»,
          Elixir.Aikido.AI.Proxy.Routing.«do_transition/4»,
          Erlang.maps.«put/3», Erlang.maps.«update/3», Erlang.erlang.«and/2», Lynx.Term.getMapKeys, fetch, presence, lookup, lookup_nil, lookup_cons,
          Lynx.Term.mapLookup_mapPut, Erlang.erlang.«==/2», Erlang.erlang.«=:=/2»,
          Erlang.erlang.«>=/2», Ordering.isGE_iff_ne_lt, Int.compare_eq_lt] at requires ⊢ <;> simp_all
        """
  end

  laws "cancellation preserves arbitrary production state",
    options: [maxHeartbeats: 4_000_000, maxRecDepth: 8192] do
    law cancellation_preserves_budget_and_deadline(
          id,
          name,
          targets,
          policy,
          required,
          fields,
          deadline,
          now,
          unknown,
          pending,
          status
        ),
        requires:
          is_map(fields) and is_integer(deadline) and is_integer(now) and is_integer(unknown) and
            now < deadline and status in [:ready, :attempting],
        ensures:
          finished?(
            {id, name, targets, policy, required},
            fields,
            {deadline, now, unknown, pending, status},
            :cancel,
            :cancelled
          ),
        proof: ~LEAN"""
        cases fields <;> simp [«cancellation_preserves_budget_and_deadline:requires/11»] at requires
        rename_i entries
        cases deadline <;> simp at requires
        rename_i cutoff
        cases now <;> simp at requires
        rename_i time
        cases unknown <;> simp at requires
        rename_i count
        cases status <;> simp at requires
        rename_i mode
        have lookup (items : List (Lynx.Term × Lynx.Term)) (key : Lynx.Term) :
            Option.map Prod.snd (List.find? (fun entry =>
              decide (Lynx.Term.compareExact (Lynx.Term.fuel key entry.1) key entry.1 = .eq)) items) =
            Lynx.Term.mapLookup items key := by
          simp only [Lynx.Term.mapLookup, Lynx.Term.equalExact_eq_decide]
        have lookup_nil (key : Lynx.Term) : Lynx.Term.mapLookup [] key = none := rfl
        have lookup_cons (item value key : Lynx.Term) (items : List (Lynx.Term × Lynx.Term)) :
            Lynx.Term.mapLookup ((item, value) :: items) key =
            if Lynx.Term.equalExact (Lynx.Term.fuel key item) key item then some value
            else Lynx.Term.mapLookup items key := by
          simp only [Lynx.Term.mapLookup, List.find?_cons]
          split <;> simp_all
        have presence (items : List (Lynx.Term × Lynx.Term)) (key : Lynx.Term) :
            (List.find? (fun entry =>
              decide (Lynx.Term.compareExact (Lynx.Term.fuel key entry.1) key entry.1 = .eq)) items).isSome =
            (Lynx.Term.mapLookup items key).isSome := by
          simp [Lynx.Term.mapLookup, Lynx.Term.equalExact_eq_decide]
        have modes : mode = "ready" ∨ mode = "attempting" := by
          by_cases ready : mode = "ready" <;> simp_all
        rcases modes with rfl | rfl
        all_goals
          have same_nil :
              (Lynx.Term.compareExact (Lynx.Term.fuel pending (.atom "nil")) pending (.atom "nil") = .eq) ↔
                pending = .atom "nil" := by
            constructor
            · exact Lynx.Term.eq_of_canonical canonical_pending (by constructor)
            · intro equal; subst pending; rfl
          by_cases absent : pending = Lynx.Term.atom "nil"
        all_goals
            simp (config := { maxSteps := 1000000 }) [«cancellation_preserves_budget_and_deadline:ensures/11», «finished?/5», «configuration/1»,
              Elixir.Aikido.AI.Proxy.Config.«identity/1», Elixir.Aikido.AI.Proxy.Routing.«transition/4»,
              Elixir.Aikido.AI.Proxy.Routing.«do_transition/4», Elixir.Aikido.AI.Proxy.Routing.«finish/2»,
              Erlang.maps.«put/3», Erlang.maps.«update/3», Lynx.Term.getMapKeys, presence, lookup, lookup_nil, lookup_cons,
              Lynx.Term.mapLookup_mapPut, absent, Erlang.erlang.«==/2», Erlang.erlang.«=:=/2»,
              Erlang.erlang.«>=/2», Ordering.isGE_iff_ne_lt, Int.compare_eq_lt] at requires ⊢ <;> simp_all
        """
  end

  laws "stale outcomes preserve arbitrary production state",
    options: [maxHeartbeats: 4_000_000, maxRecDepth: 8192] do
    law stale_reservations_cannot_change_any_field(
          id,
          name,
          targets,
          policy,
          required,
          fields,
          deadline,
          now,
          request_id,
          attempt,
          target,
          difference
        ),
        requires:
          is_map(fields) and is_integer(deadline) and is_integer(now) and now < deadline and
            is_integer(attempt) and is_integer(difference) and difference != 0,
        ensures:
          stale?(
            {id, name, targets, policy, required},
            fields,
            {deadline, now},
            request_id,
            attempt,
            target,
            difference
          ),
        proof: ~LEAN"""
        cases fields <;> simp [«stale_reservations_cannot_change_any_field:requires/12»] at requires
        rename_i entries
        cases deadline <;> simp at requires
        rename_i cutoff
        cases now <;> simp at requires
        rename_i time
        cases attempt <;> simp at requires
        rename_i ordinal
        cases difference <;> simp at requires
        rename_i offset
        have lookup (items : List (Lynx.Term × Lynx.Term)) (key : Lynx.Term) :
            Option.map Prod.snd (List.find? (fun entry =>
              decide (Lynx.Term.compareExact (Lynx.Term.fuel key entry.1) key entry.1 = .eq)) items) =
            Lynx.Term.mapLookup items key := by
          simp only [Lynx.Term.mapLookup, Lynx.Term.equalExact_eq_decide]
        have lookup_nil (key : Lynx.Term) : Lynx.Term.mapLookup [] key = none := rfl
        have lookup_cons (item value key : Lynx.Term) (items : List (Lynx.Term × Lynx.Term)) :
            Lynx.Term.mapLookup ((item, value) :: items) key =
            if Lynx.Term.equalExact (Lynx.Term.fuel key item) key item then some value
            else Lynx.Term.mapLookup items key := by
          simp only [Lynx.Term.mapLookup, List.find?_cons]
          split <;> simp_all
        have presence (items : List (Lynx.Term × Lynx.Term)) (key : Lynx.Term) :
            (List.find? (fun entry =>
              decide (Lynx.Term.compareExact (Lynx.Term.fuel key entry.1) key entry.1 = .eq)) items).isSome =
            (Lynx.Term.mapLookup items key).isSome := by
          simp [Lynx.Term.mapLookup, Lynx.Term.equalExact_eq_decide]

        have fetch (items : List (Lynx.Term × Lynx.Term)) (key : Lynx.Term) :
            Erlang.erlang.«map_get/2» key (.map items) =
            (match Lynx.Term.mapLookup items key with
              | some value => Except.ok value
              | none => Except.error (Lynx.Exception.error (.tuple #[.atom "badkey", key]))) := by
          simp only [Erlang.erlang.«map_get/2», Lynx.Term.mapLookup, Lynx.Term.equalExact_eq_decide]
          generalize selected : List.find? (fun entry => decide (Lynx.Term.compareExact (Lynx.Term.fuel key entry.1) key entry.1 = .eq)) items = found
          cases found <;> rfl

        have different : ordinal + offset ≠ ordinal := by omega
        simp (config := { maxSteps := 1000000 }) [«stale_reservations_cannot_change_any_field:ensures/12», «stale?/7», «configuration/1»,
          Elixir.Aikido.AI.Proxy.Config.«identity/1», Elixir.Aikido.AI.Proxy.Routing.«transition/4»,
          Elixir.Aikido.AI.Proxy.Routing.«do_transition/4»,
          Erlang.maps.«put/3», Erlang.erlang.«and/2», Lynx.Term.getMapKeys, fetch, lookup, lookup_nil, lookup_cons,
          Lynx.Term.mapLookup_mapPut, Erlang.erlang.«==/2», Erlang.erlang.«=:=/2»,
          Erlang.erlang.«>=/2», Ordering.isGE_iff_ne_lt, Int.compare_eq_lt, different] at requires ⊢ <;> simp_all
        """
  end
end
