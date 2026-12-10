defmodule Aikido.AI.Proxy.RequestState do
  @moduledoc "Secret-free logical request state adopted before each effect."
  use Ash.TypedStruct

  typed_struct do
    field :config_id, :term do
      description "Pinned configuration revision identity."
      allow_nil? false
    end

    field :request_id, :string do
      description "Logical request identity supplied by the I/O boundary."
      allow_nil? false
    end

    field :correlation, :map do
      description "Non-secret run and turn identifiers joining native attempt events."
      default %{}
      allow_nil? false
    end

    field :deadline_at, :integer do
      description "Original absolute cutoff, never extended by transitions."
      allow_nil? false
    end

    field :remaining, :integer do
      description "Unreserved attempt budget."
      allow_nil? false
      constraints min: 0
    end

    field :reservations, :integer do
      description "Total reserved attempts, including resolver failures."
      default 0
      allow_nil? false
    end

    field :dispatches, :integer do
      description "Accepted outcomes with observed native provider invocation; not a transport-submission count."
      default 0
      allow_nil? false
    end

    field :unknown_dispatches, :integer do
      description "Completed reservations whose native provider invocation remains unknown, including interrupted work."
      default 0
      allow_nil? false
    end

    field :reserved_at, :integer do
      description "Explicit boundary time of the current reservation."
    end

    field :pending, :tuple do
      description "Current reservation identity and configured target ID."

      constraints fields: [
                    attempt: [type: :integer, allow_nil?: false, constraints: [min: 1]],
                    target_id: [type: :atom, allow_nil?: false]
                  ]
    end

    field :remaining_targets, {:array, :atom} do
      description "Ordered fallback targets remaining after the current reservation."
      default []
      allow_nil? false
    end

    field :cooldowns, :map do
      description "Request-local absolute capacity cutoffs from provider evidence or retry policy."
      default %{}
      allow_nil? false
    end

    field :wait_until, :integer do
      description "Absolute observed capacity cutoff pending a correlated wake event."
    end

    field :committed?, :boolean do
      description "Monotonic generation commitment."
      default false
      allow_nil? false
    end

    field :status, Aikido.AI.Proxy.Types.Status do
      description "Request lifecycle."
      default :ready
      allow_nil? false
    end

    field :result, Aikido.AI.Proxy.Types.Result do
      description "Normalized routing terminal result classification."
    end

    field :last_outcome, Aikido.AI.Proxy.Outcome do
      description "Last accepted normalized routing outcome for public failure details."
    end

    field :usage, {:array, :map} do
      description "Usage from each accepted outcome, counted at most once."
      default []
      allow_nil? false
    end
  end
end
