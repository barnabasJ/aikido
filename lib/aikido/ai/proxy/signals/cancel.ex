defmodule Aikido.AI.Proxy.Signals.Cancel do
  @moduledoc "Typed internal proxy cancel event."
  use Aikido.Signal

  signal do
    type "ai.proxy.cancel"

    schema do
      attribute :now, :integer do
        description "Boundary timestamp for cancellation."
        allow_nil? false
      end
    end
  end
end
