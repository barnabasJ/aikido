defmodule Aikido.AI.Proxy.Types.Result do
  @moduledoc "Fixed proxy result values."
  use Ash.Type.Enum,
    values: [:success, :cancelled, :expired, :exhausted, :no_target, :failed, :partial_output]
end
