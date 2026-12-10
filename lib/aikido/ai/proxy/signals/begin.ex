defmodule Aikido.AI.Proxy.Signals.Begin do
  @moduledoc "Typed internal proxy begin event."
  use Aikido.Signal

  signal do
    type "ai.proxy.begin"

    schema do
      attribute :owner, :term do
        description "Transient API caller owning cancellation and inline input."
        allow_nil? false
      end

      attribute :mode, Aikido.AI.Proxy.Types.Mode do
        description "Native buffered or streaming operation."
        default :buffered
      end

      attribute :now, :integer do
        description "Boundary timestamp used by the pure transition."
        allow_nil? false
      end
    end
  end
end
