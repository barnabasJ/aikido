defmodule Aikido.AI.Proxy.Types.Mode do
  @moduledoc "Supported native text operations."
  use Ash.Type.Enum, values: [:buffered, :stream]
end
