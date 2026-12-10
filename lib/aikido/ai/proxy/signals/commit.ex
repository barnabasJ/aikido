defmodule Aikido.AI.Proxy.Signals.Commit do
  @moduledoc "Typed internal proxy commit event."
  use Aikido.Signal

  signal do
    type "ai.proxy.commit"

    schema do
      attribute :request_id, :string do
        description "Logical request identity."
        allow_nil? false
      end

      attribute :attempt, :integer do
        description "Reservation ordinal."
        allow_nil? false
      end

      attribute :target_id, :atom do
        description "Reserved target."
        allow_nil? false
      end

      attribute :now, :integer do
        description "Boundary timestamp before content exposure."
        allow_nil? false
      end
    end
  end
end
