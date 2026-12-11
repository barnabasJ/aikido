defmodule AgentExamples.ProxyDemo.Credentials do
  @moduledoc "Scoped synthetic credentials; no settings, secrets or OAuth services are read."
  @behaviour Aikido.AI.Proxy.CredentialResolver

  @impl true
  def resolve(%{id: id}, %{actor: %{id: owner}, tenant: "playground"}, _controls)
      when id in [:primary, :backup, :fast] and is_binary(owner) do
    {:ok, [api_key: "synthetic-playground-#{id}"]}
  end

  def resolve(_, _, _), do: {:error, :unauthorized}
end
