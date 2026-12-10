defmodule Aikido.AI.Proxy.Types.OutcomeKind do
  @moduledoc "Fixed proxy outcomekind values."
  use Ash.Type.Enum,
    values: [
      :success,
      :rate_limited,
      :quota_exhausted,
      :authentication,
      :invalid_request,
      :uncertain,
      :resolver_failed,
      :stream_failed
    ]
end
