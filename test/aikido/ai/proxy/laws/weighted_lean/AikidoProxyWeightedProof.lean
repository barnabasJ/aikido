module

public import Elixir.Aikido.AI.Proxy.Weighted

@[expose] public section

set_option maxHeartbeats 1000000

namespace AikidoProxyWeightedProof
open Lynx
open Elixir.Aikido.AI.Proxy

def encoded_weights : List (String × Int) → Term
  | [] => .nil
  | (id, weight) :: rest => .cons (.tuple #[.atom id, .integer weight]) (encoded_weights rest)

theorem selects_head_interval (id : String) (weight ticket : Int) (rest : Term)
    (positive : 0 < weight) (nonnegative : 0 ≤ ticket) (inside : ticket < weight) :
    Weighted.«choose/2» (.cons (.tuple #[.atom id, .integer weight]) rest) (.integer ticket) =
      .ok (.tuple #[.atom "ok", .atom id]) := by
  simp [Weighted.«choose/2», Erlang.erlang.«>/2», Erlang.erlang.«>=/2»,
    Erlang.erlang.«</2», Ordering.isGE_iff_ne_lt, Int.compare_eq_gt,
    Int.compare_eq_lt, positive, nonnegative, inside]

theorem consumes_head_interval (id : String) (weight ticket : Int) (rest : Term)
    (nonnegative : 0 ≤ weight) (outside : weight ≤ ticket) :
    Weighted.«choose/2» (.cons (.tuple #[.atom id, .integer weight]) rest) (.integer ticket) =
      Weighted.«choose/2» rest (.integer (ticket - weight)) := by
  have ticket_nonnegative : 0 ≤ ticket := by omega
  have not_inside : ¬ ticket < weight := by omega
  by_cases positive : 0 < weight
  all_goals simp [Weighted.«choose/2», Erlang.erlang.«>/2», Erlang.erlang.«>=/2»,
    Erlang.erlang.«</2», Ordering.isGE_iff_ne_lt, Int.compare_eq_gt,
    Int.compare_eq_lt, positive, nonnegative, ticket_nonnegative, not_inside]

/-- Every finite valid pool returns a defined result, and every winner has
positive configured weight. Pool length, weights and ticket are unbounded. -/
theorem finite_pool_is_defined_and_selects_positive_member
    (entries : List (String × Int)) (ticket : Int)
    (valid : ∀ entry ∈ entries, 0 ≤ entry.2) (nonnegative : 0 ≤ ticket) :
    ∃ result : Term,
      Weighted.«choose/2» (encoded_weights entries) (.integer ticket) = .ok result ∧
      (result = .atom "none" ∨
        ∃ id weight, (id, weight) ∈ entries ∧ 0 < weight ∧
          result = .tuple #[.atom "ok", .atom id]) := by
  induction entries generalizing ticket with
  | nil =>
    exact ⟨.atom "none", by simp [encoded_weights, Weighted.«choose/2»], Or.inl rfl⟩
  | cons entry rest ih =>
    rcases entry with ⟨id, weight⟩
    have weight_nonnegative : 0 ≤ weight := valid (id, weight) (by simp)
    by_cases inside : ticket < weight
    · have positive : 0 < weight := by omega
      refine ⟨.tuple #[.atom "ok", .atom id], ?_, Or.inr ⟨id, weight, by simp, positive, rfl⟩⟩
      exact selects_head_interval id weight ticket (encoded_weights rest) positive nonnegative inside
    · have outside : weight ≤ ticket := by omega
      have next_nonnegative : 0 ≤ ticket - weight := by omega
      obtain ⟨result, selected, member⟩ := ih (ticket - weight)
        (by intro item membership; exact valid item (by simp [membership])) next_nonnegative
      refine ⟨result, ?_, ?_⟩
      · change Weighted.«choose/2» (.cons (.tuple #[.atom id, .integer weight]) (encoded_weights rest)) (.integer ticket) = .ok result
        rw [consumes_head_interval id weight ticket (encoded_weights rest) weight_nonnegative outside, selected]
      · rcases member with absent | ⟨selected_id, selected_weight, membership, positive, identity⟩
        · exact Or.inl absent
        · exact Or.inr ⟨selected_id, selected_weight, by simp [membership], positive, identity⟩

def total_weight : List (String × Int) → Int
  | [] => 0
  | (_, weight) :: rest => weight + total_weight rest

/-- Every ticket inside the full weighted interval reaches a positive member. -/
theorem every_ticket_inside_the_pool_selects_a_positive_member
    (entries : List (String × Int)) (ticket : Int)
    (valid : ∀ entry ∈ entries, 0 ≤ entry.2)
    (nonnegative : 0 ≤ ticket) (inside_pool : ticket < total_weight entries) :
    ∃ id weight, (id, weight) ∈ entries ∧ 0 < weight ∧
      Weighted.«choose/2» (encoded_weights entries) (.integer ticket) =
        .ok (.tuple #[.atom "ok", .atom id]) := by
  induction entries generalizing ticket with
  | nil => simp [total_weight] at inside_pool; omega
  | cons entry rest ih =>
    rcases entry with ⟨id, weight⟩
    have weight_nonnegative : 0 ≤ weight := valid (id, weight) (by simp)
    by_cases inside : ticket < weight
    · have positive : 0 < weight := by omega
      exact ⟨id, weight, by simp, positive,
        selects_head_interval id weight ticket (encoded_weights rest) positive nonnegative inside⟩
    · have outside : weight ≤ ticket := by omega
      have next_nonnegative : 0 ≤ ticket - weight := by omega
      have next_inside : ticket - weight < total_weight rest := by
        simp [total_weight] at inside_pool
        omega
      obtain ⟨selected_id, selected_weight, membership, positive, selected⟩ :=
        ih (ticket - weight) (by intro item membership; exact valid item (by simp [membership]))
          next_nonnegative next_inside
      refine ⟨selected_id, selected_weight, by simp [membership], positive, ?_⟩
      change Weighted.«choose/2» (.cons (.tuple #[.atom id, .integer weight]) (encoded_weights rest)) (.integer ticket) = _
      rw [consumes_head_interval id weight ticket (encoded_weights rest) weight_nonnegative outside, selected]

end AikidoProxyWeightedProof
