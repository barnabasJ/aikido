defmodule Aikido.AI.Proxy.Policy do
  @moduledoc "Ordered safe fallback with a single budget for proxy target calls."
  use Ash.TypedStruct

  typed_struct do
    field :session_key, :string do
      description "Optional stable application session/thread identity; otherwise callers supply a session key and native agents use their identity."
      constraints min_length: 1
    end

    field :routing, Aikido.AI.Proxy.Types.Routing do
      description "Ordered selection or weighted assignment retained by a session affinity."
      default :ordered
      allow_nil? false
    end

    field :max_attempts, :integer do
      description "Maximum reservations including failed credential preparation."
      default 3
      allow_nil? false
      constraints min: 1, max: 100
    end

    field :rate_limit_fallback_after_ms, :integer do
      description "Prefer an eligible fallback over waiting longer than this for the current target."
      default 5_000
      allow_nil? false
      constraints min: 0, max: 4_294_967_295
    end

    field :rate_limit_backoff_ms, :integer do
      description "Request-local retry delay when a rejected rate limit has no usable reset evidence."
      default 1_000
      allow_nil? false
      constraints min: 1, max: 4_294_967_295
    end

    field :fallback, Aikido.AI.Proxy.Types.Fallback do
      description "Replay policy for explicitly rejected requests."
      default :safe_only
      allow_nil? false
    end

    field :timeout_ms, :integer do
      description "Total request duration including credential preparation and consumption."
      default 60_000
      allow_nil? false
      constraints min: 1, max: 4_294_967_295
    end
  end
end
