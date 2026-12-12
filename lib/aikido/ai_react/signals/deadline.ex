defmodule Aikido.AiReact.Signals.Deadline do
  @moduledoc "Internal request-correlated run deadline check or observed expiry."
  use Aikido.Signal

  signal do
    type "ai.react.deadline"

    schema do
      attribute :request_id, :string do
        description "Run identifier that owns the timer."
        allow_nil? false
      end

      attribute :deadline_at, :integer do
        description "Original absolute Unix-millisecond cutoff; never recomputed from a delay."
        allow_nil? false
      end

      attribute :observed_at, :integer do
        description "Wall-clock observation from the deadline directive; nil requests a fresh check."
      end
    end
  end
end
