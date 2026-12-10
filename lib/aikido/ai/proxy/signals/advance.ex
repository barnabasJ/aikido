defmodule Aikido.AI.Proxy.Signals.Advance do
  @moduledoc "Correlated capacity wake with actual boundary time."
  use Aikido.Signal

  signal do
    type "ai.proxy.advance"

    schema do
      attribute :request_id, :string do
        description "Request owning this wake."
        allow_nil? false
      end

      attribute :now, :integer do
        description "Actual boundary time when the wait ended."
        allow_nil? false
      end
    end
  end
end
