defmodule Aikido.AI.Proxy.StreamClassificationLawsTest do
  use ExUnit.Case, async: true
  use Lynx.Case
  alias Aikido.AI.Proxy.Failure

  laws "stream acceptance evidence" do
    law protocol_replay_requires_an_explicit_capacity_code(code),
      ensures:
        Failure.replay?(Failure.stream_code(code)) ===
          code in [
            "rate_limit_exceeded",
            "rate_limit_error",
            "too_many_requests",
            "insufficient_quota",
            "quota_exceeded"
          ],
      proof: ~LEAN"""
      simp only [«protocol_replay_requires_an_explicit_capacity_code:ensures/1»,
        Elixir.Aikido.AI.Proxy.Failure.«stream_code/1»]
      repeat first
      | split
      | simp_all [Elixir.Aikido.AI.Proxy.Failure.«replay?/1», Erlang.erlang.«=:=/2»]
      """

    law response_activity_forbids_replay(kind),
      ensures: not Failure.replay?(Failure.classify_stream(kind, true)),
      proof: ~LEAN"""
      cases kind <;> simp [«response_activity_forbids_replay:ensures/1»,
        Elixir.Aikido.AI.Proxy.Failure.«classify_stream/2»,
        Elixir.Aikido.AI.Proxy.Failure.«replay?/1», Erlang.erlang.«not/1»]
      rename_i name
      by_cases rate : name = "rate_limited" <;> by_cases quota : name = "quota_exhausted" <;> simp_all
      """

    law no_response_activity_preserves_classification(kind),
      ensures: Failure.classify_stream(kind, false) === kind,
      proof: ~LEAN"""
      simp [«no_response_activity_preserves_classification:ensures/1»,
        Elixir.Aikido.AI.Proxy.Failure.«classify_stream/2»]
      """
  end
end
