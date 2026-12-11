defmodule Aikido.AI.Proxy.Types.Routing do
  @moduledoc "Supported proxy selection algorithms."
  use Ash.Type.Enum, values: [:ordered, :weighted_sticky]
end
