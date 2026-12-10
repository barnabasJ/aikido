defmodule Aikido.AI.Proxy.TerminalMapLawsTest do
  use ExUnit.Case, async: true
  use Lynx.Case
  alias Aikido.AI.Proxy.{Config, Routing}

  def inert?(id, name, targets, policy, required, fields, event, now) do
    config = %Config{
      id: id,
      name: name,
      targets: targets,
      policy: policy,
      required_capabilities: required
    }

    state = fields |> Map.put(:config_id, Config.identity(config)) |> Map.put(:status, :terminal)
    Routing.transition(config, state, event, now) === {:ok, state, []}
  end

  def steps?([]), do: true
  def steps?([{_, _} | rest]), do: steps?(rest)
  def steps?(_), do: false

  def sequence_inert?([], _id, _name, _targets, _policy, _required, _fields), do: true

  def sequence_inert?([{event, now} | rest], id, name, targets, policy, required, fields) do
    inert?(id, name, targets, policy, required, fields, event, now) &&
      sequence_inert?(rest, id, name, targets, policy, required, fields)
  end

  laws "terminal production transition preserves arbitrary state fields" do
    law terminal_preserves_every_field(id, name, targets, policy, required, fields, event, now),
      requires: is_map(fields),
      ensures: inert?(id, name, targets, policy, required, fields, event, now),
      proof: ~LEAN"""
      cases fields <;> simp [«terminal_preserves_every_field:requires/8»] at requires
      rename_i entries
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
      simp (config := { maxSteps := 1000000 }) [«terminal_preserves_every_field:ensures/8», «inert?/8»,
        Elixir.Aikido.AI.Proxy.Config.«identity/1», Elixir.Aikido.AI.Proxy.Routing.«transition/4»,
        Elixir.Aikido.AI.Proxy.Routing.«do_transition/4», Erlang.maps.«put/3»,
        Lynx.Term.getMapKeys, lookup, lookup_nil, lookup_cons, Lynx.Term.mapLookup_mapPut, Erlang.erlang.«==/2», Erlang.erlang.«=:=/2»]
      """

    law terminal_sequences_preserve_every_field(
          steps,
          id,
          name,
          targets,
          policy,
          required,
          fields
        ),
        requires: is_map(fields) and steps?(steps),
        ensures: sequence_inert?(steps, id, name, targets, policy, required, fields),
        proof: ~LEAN"""
        cases fields <;> simp [«terminal_sequences_preserve_every_field:requires/7»] at requires
        rename_i entries
        induction steps using «steps?/1».induct with
        | case1 => simp [«terminal_sequences_preserve_every_field:ensures/7», «sequence_inert?/7»]
        | case2 event time rest ih =>
          simp [«steps?/1»] at requires
          have restCanonical : rest.Canonical := by cases canonical_steps; assumption
          have pairCanonical : (Lynx.Term.tuple #[event, time]).Canonical := by cases canonical_steps; assumption
          have eventCanonical : event.Canonical := by
            cases pairCanonical
            rename_i all
            exact all event (by simp)
          have timeCanonical : time.Canonical := by
            cases pairCanonical
            rename_i all
            exact all time (by simp)
          have accepted := «terminal_preserves_every_field/8» id name targets policy required (.map entries) event time
            canonical_id canonical_name canonical_targets canonical_policy canonical_required canonical_fields
            eventCanonical timeCanonical (by simp [«terminal_preserves_every_field:requires/8»])
          have head : «inert?/8» id name targets policy required (.map entries) event time = .ok Lynx.Term.true := by
            simpa [«terminal_preserves_every_field:ensures/8»] using accepted
          have tail := ih restCanonical (by simp [requires])
          simpa [«terminal_sequences_preserve_every_field:ensures/7», «sequence_inert?/7», head] using tail
        | case3 input notNil notCons =>
          simp_all [«steps?/1»]
        """
  end
end
