defmodule Aikido.AI.Proxy.Outcome do
  @moduledoc "Normalized routing attempt evidence without authentication or raw SDK errors."
  use Ash.TypedStruct

  typed_struct do
    field :request_id, :string do
      description "Logical request identity."
      allow_nil? false
    end

    field :attempt, :integer do
      description "Reservation ordinal used as attempt identity."
      allow_nil? false
      constraints min: 1
    end

    field :target_id, :atom do
      description "Configured target selected by this reservation."
      allow_nil? false
    end

    field :kind, Aikido.AI.Proxy.Types.OutcomeKind do
      description "Normalized provider or credential preparation outcome."
      allow_nil? false
    end

    field :dispatched?, :boolean do
      description "Native provider invocation evidence: false for rejected preparation, true for observed requests, nil when unknown. Native transport negotiation is not counted separately."
    end

    field :correlation, :map do
      description "Non-secret owning run and turn identifiers."
      default %{}
      allow_nil? false
    end

    field :config_id, :term do
      description "Pinned structural configuration identity."
    end

    field :reserved_at, :integer do
      description "Explicit boundary time at reservation."
    end

    field :finished_at, :integer do
      description "Boundary time when this outcome was reported."
    end

    field :usage_completeness, Aikido.AI.Proxy.Types.UsageCompleteness do
      description "Unknown usage is distinct from measured zero."
      default :unknown
      allow_nil? false
    end

    field :cooldown_until, :integer do
      description "Observed absolute retry cutoff for the selected capacity group."
    end

    field :usage, :map do
      description "Observed usage; nil means unknown rather than measured zero."
    end
  end
end
