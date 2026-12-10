defmodule Aikido.AI.Proxy.SelectionLawsTest do
  use ExUnit.Case, async: true
  use Lynx.Case
  alias Aikido.AI.Proxy.Routing

  def valid?([]), do: true

  def valid?([{id, enabled, compatible, cutoff} | rest]),
    do:
      is_atom(id) and is_boolean(enabled) and is_boolean(compatible) and is_integer(cutoff) and
        valid?(rest)

  def valid?(_), do: false

  def member?([], _id), do: false
  def member?([{candidate, _, _, _} | rest], id), do: candidate === id or member?(rest, id)

  def selected_member?(candidates, now) do
    case Routing.select(candidates, now) do
      :none -> true
      {:ok, id} -> member?(candidates, id)
    end
  end

  def ordered_result?([], _now, result), do: result === :none

  def ordered_result?([{id, enabled, compatible, cutoff} | rest], now, result) do
    if enabled and compatible and cutoff <= now,
      do: result === {:ok, id},
      else: ordered_result?(rest, now, result)
  end

  def first_eligible?(candidates, now),
    do: ordered_result?(candidates, now, Routing.select(candidates, now))

  laws "configured eligible membership" do
    law selection_is_a_configured_member(candidates, now),
      requires: valid?(candidates) and is_integer(now),
      ensures: selected_member?(candidates, now),
      proof: ~LEAN"""
      have boolean_cases (term : Lynx.Term)
          (valid : Erlang.erlang.«is_boolean/1» term = .ok Lynx.Term.true) :
          term = Lynx.Term.true ∨ term = Lynx.Term.false := by
        unfold Erlang.erlang.«is_boolean/1» at valid
        split at valid <;> simp_all
      induction candidates using «valid?/1».induct with
      | case1 => simp [«selection_is_a_configured_member:ensures/2», «selected_member?/2»,
          Elixir.Aikido.AI.Proxy.Routing.«select/2»]
      | case2 id enabled compatible cutoff rest ih =>
        simp [«selection_is_a_configured_member:requires/2», «valid?/1»] at requires
        obtain ⟨⟨⟨⟨⟨idAtom, enabledBool⟩, compatibleBool⟩, cutoffInt⟩, restValid⟩, nowInt⟩ := requires
        have restCanonical : rest.Canonical := by cases canonical_candidates; assumption
        have tail := ih restCanonical (by simp [«selection_is_a_configured_member:requires/2», restValid, nowInt])
        cases id <;> simp at idAtom
        rename_i idName
        cases cutoff <;> simp at cutoffInt
        rename_i cutoffValue
        cases now <;> simp at nowInt
        rename_i nowValue
        rcases boolean_cases enabled enabledBool with rfl | rfl <;>
          rcases boolean_cases compatible compatibleBool with rfl | rfl
        all_goals
          by_cases exceeded : nowValue < cutoffValue
          all_goals
            simp [«selection_is_a_configured_member:ensures/2», «selected_member?/2»,
              Elixir.Aikido.AI.Proxy.Routing.«select/2», Elixir.Aikido.AI.Proxy.Routing.«eligible?/4»,
              Erlang.erlang.«=</2», Ordering.isLE_iff_ne_gt, Int.compare_eq_gt, exceeded, «member?/2»]
        all_goals
          cases selected : Elixir.Aikido.AI.Proxy.Routing.«select/2» rest (.integer nowValue) with
          | error error => simp [«selection_is_a_configured_member:ensures/2», «selected_member?/2», selected] at tail
          | ok value =>
            simp [«selection_is_a_configured_member:ensures/2», «selected_member?/2», selected] at tail
            split at tail <;> simp_all [Erlang.erlang.«=:=/2»]
      | case3 input notNil notCons =>
        simp_all [«selection_is_a_configured_member:requires/2», «valid?/1»]
      """

    law selection_is_first_eligible(candidates, now),
      requires: valid?(candidates) and is_integer(now),
      ensures: first_eligible?(candidates, now),
      proof: ~LEAN"""
      have boolean_cases (term : Lynx.Term)
          (valid : Erlang.erlang.«is_boolean/1» term = .ok Lynx.Term.true) :
          term = Lynx.Term.true ∨ term = Lynx.Term.false := by
        unfold Erlang.erlang.«is_boolean/1» at valid
        split at valid <;> simp_all
      induction candidates using «valid?/1».induct with
      | case1 => simp [«selection_is_first_eligible:ensures/2», «first_eligible?/2», «ordered_result?/3»,
          Elixir.Aikido.AI.Proxy.Routing.«select/2»]
      | case2 id enabled compatible cutoff rest ih =>
        simp [«selection_is_first_eligible:requires/2», «valid?/1»] at requires
        obtain ⟨⟨⟨⟨⟨idAtom, enabledBool⟩, compatibleBool⟩, cutoffInt⟩, restValid⟩, nowInt⟩ := requires
        have restCanonical : rest.Canonical := by cases canonical_candidates; assumption
        have tail := ih restCanonical (by simp [«selection_is_first_eligible:requires/2», restValid, nowInt])
        cases id <;> simp at idAtom
        rename_i idName
        cases cutoff <;> simp at cutoffInt
        rename_i cutoffValue
        cases now <;> simp at nowInt
        rename_i nowValue
        rcases boolean_cases enabled enabledBool with rfl | rfl <;>
          rcases boolean_cases compatible compatibleBool with rfl | rfl
        all_goals
          by_cases exceeded : nowValue < cutoffValue
          all_goals
            simp_all [«selection_is_first_eligible:ensures/2», «first_eligible?/2», «ordered_result?/3»,
              Elixir.Aikido.AI.Proxy.Routing.«select/2», Elixir.Aikido.AI.Proxy.Routing.«eligible?/4»,
              Erlang.erlang.«=</2», Ordering.isLE_iff_ne_gt, Int.compare_eq_gt]
      | case3 input notNil notCons =>
        simp_all [«selection_is_first_eligible:requires/2», «valid?/1»]
      """
  end
end
