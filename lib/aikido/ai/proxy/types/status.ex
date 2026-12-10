defmodule Aikido.AI.Proxy.Types.Status do
  @moduledoc "Fixed proxy status values."
  use Ash.Type.Enum, values: [:ready, :attempting, :terminal]
end
