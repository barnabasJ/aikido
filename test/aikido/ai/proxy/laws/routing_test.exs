defmodule Aikido.AI.Proxy.RoutingLawsTest do
  use ExUnit.Case, async: true
  use Lynx.Case

  alias Aikido.AI.Proxy.{Failure, Routing}

  laws "reservation and safe replay" do
    law commitment_blocks_reservation(remaining, terminal, deadline, now),
      ensures: Routing.reserve(remaining, true, terminal, deadline, now) === {:error, :committed},
      proof: ~LEAN"""
      simp [«commitment_blocks_reservation:ensures/4», Elixir.Aikido.AI.Proxy.Routing.«reserve/5»]
      """

    law terminal_blocks_reservation(remaining, deadline, now),
      ensures: Routing.reserve(remaining, false, true, deadline, now) === {:error, :terminal},
      proof: ~LEAN"""
      simp [«terminal_blocks_reservation:ensures/3», Elixir.Aikido.AI.Proxy.Routing.«reserve/5»]
      """

    law expired_cannot_reserve(remaining),
      ensures: Routing.reserve(remaining, false, false, 10, 10) === {:error, :expired},
      proof: ~LEAN"""
      simp [«expired_cannot_reserve:ensures/1», Elixir.Aikido.AI.Proxy.Routing.«reserve/5»]
      """

    law reservation_consumes_one(remaining),
      requires: is_integer(remaining) and remaining > 0,
      ensures: Routing.reserve(remaining, false, false, 10, 0) === {:ok, remaining - 1},
      proof: ~LEAN"""
      cases remaining <;> simp [«reservation_consumes_one:requires/1»] at requires
      rename_i n
      simp [«reservation_consumes_one:ensures/1», Elixir.Aikido.AI.Proxy.Routing.«reserve/5»,
        Erlang.erlang.«>/2», Ordering.isGT_iff_eq_gt, Int.compare_eq_gt] at requires ⊢
      simp_all
      """

    law only_rejected_capacity_replays(kind),
      ensures: Failure.replay?(kind) === kind in [:rate_limited, :quota_exhausted],
      proof: ~LEAN"""
      cases kind <;> simp [«only_rejected_capacity_replays:ensures/1»,
        Elixir.Aikido.AI.Proxy.Failure.«replay?/1»]
      rename_i value
      by_cases a : value = "rate_limited" <;>
        by_cases b : value = "quota_exhausted" <;> simp_all
      """
  end

  laws "cooldown observations" do
    law merge_never_shortens(previous, observed),
      requires: is_integer(previous) and is_integer(observed),
      ensures:
        Routing.merge_cutoff(previous, observed) >= previous and
          Routing.merge_cutoff(previous, observed) >= observed,
      proof: ~LEAN"""
      cases previous <;> simp [«merge_never_shortens:requires/2»] at requires
      rename_i p
      cases observed <;> simp at requires
      rename_i o
      by_cases increased : p < o
      all_goals
        simp [«merge_never_shortens:ensures/2», Elixir.Aikido.AI.Proxy.Routing.«merge_cutoff/2»,
          Erlang.erlang.«>/2», Ordering.isGT_iff_eq_gt, Int.compare_eq_gt, increased,
          Erlang.erlang.«>=/2», Ordering.isGE_iff_ne_lt, Int.compare_eq_lt] <;> omega
      """
  end

  laws "bounded waits" do
    law waits_respect_the_original_deadline(cutoff, now, deadline),
      requires: is_integer(cutoff) and is_integer(now) and is_integer(deadline),
      ensures:
        Routing.wait_delay(cutoff, now, deadline) >= 0 and
          Routing.wait_delay(cutoff, now, deadline) <= max(0, deadline - now),
      proof: ~LEAN"""
      cases cutoff <;> simp [«waits_respect_the_original_deadline:requires/3»] at requires
      rename_i c
      cases now <;> simp at requires
      rename_i n
      cases deadline <;> simp at requires
      rename_i d
      by_cases cd : c ≤ d <;> by_cases cn : c ≤ n <;> by_cases dn : d ≤ n
      all_goals
        simp [«waits_respect_the_original_deadline:ensures/3»,
          Elixir.Aikido.AI.Proxy.Routing.«wait_delay/3», Erlang.erlang.«min/2», Erlang.erlang.«max/2»,
          Ordering.isLE_iff_ne_gt, Ordering.isGE_iff_ne_lt, Int.compare_eq_gt, Int.compare_eq_lt,
          Erlang.erlang.«>=/2», Erlang.erlang.«=</2», cd, cn, dn] <;> omega
      """
  end

  laws "ordered selection" do
    law empty_has_no_target(now),
      ensures: Routing.select([], now) === :none,
      proof: ~LEAN"""
      simp [«empty_has_no_target:ensures/1», Elixir.Aikido.AI.Proxy.Routing.«select/2»]
      """

    law eligible_head_wins(id, rest),
      ensures: Routing.select([{id, true, true, 0} | rest], 0) === {:ok, id},
      proof: ~LEAN"""
      simp [«eligible_head_wins:ensures/2», Elixir.Aikido.AI.Proxy.Routing.«select/2», Elixir.Aikido.AI.Proxy.Routing.«eligible?/4»]
      """

    law disabled_head_excluded(id, rest),
      ensures:
        Routing.select([{:disabled, false, true, 0}, {id, true, true, 0} | rest], 0) === {:ok, id},
      proof: ~LEAN"""
      simp [«disabled_head_excluded:ensures/2», Elixir.Aikido.AI.Proxy.Routing.«select/2», Elixir.Aikido.AI.Proxy.Routing.«eligible?/4»]
      """
  end
end
