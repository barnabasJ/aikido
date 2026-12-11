defmodule Aikido.AI.Proxy.WeightedLawsTest do
  use ExUnit.Case, async: true
  use Lynx.Case
  alias Aikido.AI.Proxy.Weighted

  laws "production weighted ticket intervals" do
    law a_positive_interval_selects_its_owner(id, weight, ticket, rest),
      requires:
        is_atom(id) and is_integer(weight) and weight > 0 and is_integer(ticket) and
          ticket >= 0 and ticket < weight,
      ensures: Weighted.choose([{id, weight} | rest], ticket) === {:ok, id},
      proof: ~LEAN"""
      simp only [«a_positive_interval_selects_its_owner:requires/4»] at requires
      cases id <;> simp at requires
      rename_i idName
      cases weight <;> simp at requires
      rename_i weightValue
      cases ticket <;> simp at requires
      rename_i ticketValue
      simp_all [«a_positive_interval_selects_its_owner:ensures/4», Elixir.Aikido.AI.Proxy.Weighted.«choose/2»,
        Erlang.erlang.«>/2», Erlang.erlang.«>=/2», Erlang.erlang.«</2»,
        Ordering.isGE_iff_ne_lt, Int.compare_eq_gt, Int.compare_eq_lt]
      """

    law consuming_an_interval_preserves_the_remaining_ticket(id, weight, ticket, rest, result),
      requires:
        is_atom(id) and is_integer(weight) and weight >= 0 and is_integer(ticket) and
          ticket >= weight and Weighted.choose(rest, ticket - weight) === result,
      ensures: Weighted.choose([{id, weight} | rest], ticket) === result,
      proof: ~LEAN"""
      simp only [«consuming_an_interval_preserves_the_remaining_ticket:requires/5»] at requires
      cases id <;> simp at requires
      rename_i idName
      cases weight <;> simp at requires
      rename_i weightValue
      cases ticket <;> simp at requires
      rename_i ticketValue
      have ticket_nonnegative : 0 ≤ ticketValue := by have bounds := requires.1; omega
      have outside : ¬ ticketValue < weightValue := by have bounds := requires.1; omega
      have weight_nonnegative : 0 ≤ weightValue := requires.1.1
      have tail_result := requires.2
      by_cases positive : 0 < weightValue
      all_goals simpa [«consuming_an_interval_preserves_the_remaining_ticket:ensures/5», Elixir.Aikido.AI.Proxy.Weighted.«choose/2»,
        Erlang.erlang.«>/2», Erlang.erlang.«>=/2», Erlang.erlang.«</2», positive, weight_nonnegative, ticket_nonnegative, outside,
        Ordering.isGE_iff_ne_lt, Int.compare_eq_gt, Int.compare_eq_lt, Lynx.Except.tryWith] using tail_result
      """
  end

  laws "production weighted finite pools" do
    postlude("weighted_lean")

    law an_empty_pool_has_a_defined_result(ticket),
      ensures: Weighted.choose([], ticket) === :none,
      proof: ~LEAN"""
      simp [«an_empty_pool_has_a_defined_result:ensures/1», Elixir.Aikido.AI.Proxy.Weighted.«choose/2»]
      """
  end

  test "interval assumptions include zero weights, first tickets and exhaustion" do
    assert Weighted.choose([{:a, 0}, {:b, 3}], 0) == {:ok, :b}
    assert Weighted.choose([{:a, 2}, {:b, 3}], 1) == {:ok, :a}
    assert Weighted.choose([{:a, 2}, {:b, 3}], 2) == {:ok, :b}
    assert Weighted.choose([{:a, 2}, {:b, 3}], 5) == :none
  end
end
