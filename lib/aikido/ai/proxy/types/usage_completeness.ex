defmodule Aikido.AI.Proxy.Types.UsageCompleteness do
  @moduledoc "Whether provider usage was observed or remains unknown."
  use Ash.Type.Enum, values: [:observed, :unknown]
end
