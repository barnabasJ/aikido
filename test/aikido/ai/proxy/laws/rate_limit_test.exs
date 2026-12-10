defmodule Aikido.AI.Proxy.RateLimitLawsTest do
  use ExUnit.Case, async: true
  use Lynx.Case
  alias Aikido.AI.Proxy.Routing

  laws "request-local rate limit preference",
    options: [maxHeartbeats: 4_000_000, maxRecDepth: 8192] do
    law short_wait_preserves_current_target(remaining, cutoff, deadline, threshold, now),
      requires:
        is_integer(remaining) and is_integer(cutoff) and is_integer(deadline) and
          is_integer(threshold) and is_integer(now) and remaining > 0 and cutoff < deadline and
          cutoff - now <= threshold,
      ensures: Routing.retry_current_target?(remaining, cutoff, deadline, threshold, now, true),
      proof: ~LEAN"""
      cases remaining <;> simp [«short_wait_preserves_current_target:requires/5»] at requires
      rename_i r
      cases cutoff <;> simp at requires
      rename_i c
      cases deadline <;> simp at requires
      rename_i d
      cases threshold <;> simp at requires
      rename_i t
      cases now <;> simp at requires
      rename_i n
      by_cases enough : 0 < r <;> by_cases before : c < d <;> by_cases short : c - n ≤ t <;> by_cases longer : t < c - n
      all_goals
        simp [«short_wait_preserves_current_target:ensures/5», Elixir.Aikido.AI.Proxy.Routing.«retry_current_target?/6»,
          Erlang.erlang.«>/2», Erlang.erlang.«</2», Erlang.erlang.«=</2»,
          Ordering.isGT_iff_eq_gt, Ordering.isLT_iff_eq_lt, Ordering.isLE_iff_ne_gt,
          Int.compare_eq_gt, Int.compare_eq_lt, enough, before, longer] at requires ⊢ <;> simp_all <;> omega
      """

    law long_wait_prefers_ready_fallback(remaining, cutoff, deadline, threshold, now),
      requires:
        is_integer(remaining) and is_integer(cutoff) and is_integer(deadline) and
          is_integer(threshold) and is_integer(now) and cutoff - now > threshold,
      ensures:
        not Routing.retry_current_target?(remaining, cutoff, deadline, threshold, now, true),
      proof: ~LEAN"""
      cases remaining <;> simp [«long_wait_prefers_ready_fallback:requires/5»] at requires
      rename_i r
      cases cutoff <;> simp at requires
      rename_i c
      cases deadline <;> simp at requires
      rename_i d
      cases threshold <;> simp at requires
      rename_i t
      cases now <;> simp at requires
      rename_i n
      by_cases enough : 0 < r <;> by_cases before : c < d <;> by_cases short : c - n ≤ t <;> by_cases longer : t < c - n
      all_goals
        simp [«long_wait_prefers_ready_fallback:ensures/5», Elixir.Aikido.AI.Proxy.Routing.«retry_current_target?/6»,
          Erlang.erlang.«not/1», Erlang.erlang.«>/2», Erlang.erlang.«</2», Erlang.erlang.«=</2»,
          Ordering.isGT_iff_eq_gt, Ordering.isLT_iff_eq_lt, Ordering.isLE_iff_ne_gt,
          Int.compare_eq_gt, Int.compare_eq_lt, enough, before, longer] at requires ⊢ <;> simp_all <;> omega
      """

    law no_ready_fallback_retains_current_within_budget(
          remaining,
          cutoff,
          deadline,
          threshold,
          now
        ),
        requires:
          is_integer(remaining) and is_integer(cutoff) and is_integer(deadline) and
            is_integer(threshold) and is_integer(now) and remaining > 0 and cutoff < deadline,
        ensures:
          Routing.retry_current_target?(remaining, cutoff, deadline, threshold, now, false),
        proof: ~LEAN"""
        cases remaining <;> simp [«no_ready_fallback_retains_current_within_budget:requires/5»] at requires
        rename_i r
        cases cutoff <;> simp at requires
        rename_i c
        cases deadline <;> simp at requires
        rename_i d
        cases threshold <;> simp at requires
        rename_i t
        cases now <;> simp at requires
        rename_i n
        by_cases enough : 0 < r <;> by_cases before : c < d <;> by_cases short : c - n ≤ t <;> by_cases longer : t < c - n
        all_goals
          simp [«no_ready_fallback_retains_current_within_budget:ensures/5», Elixir.Aikido.AI.Proxy.Routing.«retry_current_target?/6»,
            Erlang.erlang.«>/2», Erlang.erlang.«</2», Erlang.erlang.«=</2»,
            Ordering.isGT_iff_eq_gt, Ordering.isLT_iff_eq_lt, Ordering.isLE_iff_ne_gt,
            Int.compare_eq_gt, Int.compare_eq_lt, enough, before, longer] at requires ⊢ <;> simp_all <;> omega
        """
  end
end
