defmodule Aikido.AI.Proxy.Signals.AttemptResult do
  @moduledoc "Typed internal proxy attempt_result event."
  use Aikido.Signal

  signal do
    type "ai.proxy.attempt_result"

    schema do
      attribute :outcome, Aikido.AI.Proxy.Outcome do
        description "Normalized routing evidence from exactly one attempt."
        allow_nil? false
      end

      attribute :now, :integer do
        description "Boundary timestamp for outcome acceptance."
        allow_nil? false
      end
    end
  end
end
