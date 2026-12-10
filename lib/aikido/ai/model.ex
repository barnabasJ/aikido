defmodule Aikido.AI.Model do
  @moduledoc "Native model input preserving direct clients and validating reference-only proxy configurations."
  use Ash.Type

  @doc "Whether model input uses the reference-only proxy configuration contract."
  def proxy?(%Aikido.AI.Proxy.Config{}), do: true
  def proxy?(%{targets: _}), do: true
  def proxy?(%{"targets" => _}), do: true
  def proxy?(_), do: false

  @impl true
  def storage_type(_), do: :term

  @impl true
  def cast_input(%Aikido.AI.Proxy.Config{} = value, _), do: Aikido.AI.Proxy.Config.validate(value)
  def cast_input(%{targets: _} = value, _), do: Aikido.AI.Proxy.Config.validate(value)
  def cast_input(%{"targets" => _} = value, _), do: Aikido.AI.Proxy.Config.validate(value)
  def cast_input(value, _), do: {:ok, value}

  @impl true
  def cast_stored(value, constraints), do: cast_input(value, constraints)

  @impl true
  def dump_to_native(value, constraints), do: cast_input(value, constraints)
end
