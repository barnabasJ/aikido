defmodule Aikido.AI.Proxy.AgentConfiguration do
  @moduledoc "Pure reference-only configuration validation at native agent boundaries."
  alias Aikido.AI.Proxy.{Client, Config}

  @doc "Validate proxy configuration while leaving existing direct clients unchanged."
  def validate(%{client: client, model: model} = configuration) do
    if client == Client || Aikido.AI.Model.proxy?(model) do
      with {:ok, model} <- Config.validate(model),
           :ok <- Aikido.AI.Proxy.RequestOptions.persisted(configuration.llm_opts) do
        {:ok, %{configuration | model: model}}
      end
    else
      {:ok, configuration}
    end
  end

  def validate(configuration), do: {:ok, configuration}

  @doc "Validate transient native preparation without retaining authentication or execution controls."
  def prepared_request(model, %Aikido.AiReact.Types.ModelRequest{} = request, controls) do
    if Aikido.AI.Model.proxy?(model) do
      with {:ok, original} <- Config.validate(model),
           {:ok, configured} <- Config.validate(request.model),
           true <- Config.identity(original) == Config.identity(configured),
           :ok <- Aikido.AI.Proxy.RequestOptions.transient(request.options) do
        {:ok,
         %{
           request
           | model: configured,
             options: Keyword.put(request.options, :aikido_proxy_controls, controls)
         }}
      else
        false -> {:error, :proxy_preparation_changed_configuration}
        error -> error
      end
    else
      if Aikido.AI.Model.proxy?(request.model),
        do: {:error, :proxy_requires_configured_model},
        else: {:ok, request}
    end
  end
end
