defmodule Aikido.AI.Extension.Verifiers.Validate do
  @moduledoc false
  use Spark.Dsl.Verifier

  @impl true
  @spec verify(dsl :: map()) :: :ok | {:error, Exception.t()}
  def verify(dsl) do
    if Aikido.Agent.Extension in Spark.extensions(dsl),
      do: validate_client(dsl),
      else:
        {:error,
         Spark.Error.DslError.exception(
           message: "AI requires Aikido.Agent.Extension",
           path: [:ai]
         )}
  end

  defp validate_client(dsl) do
    client = Spark.Dsl.Verifier.get_option(dsl, [:ai], :client, ReqLLM.Generation)

    case Ash.Type.cast_input(:module, client) do
      {:ok, module} when not is_nil(module) ->
        validate_proxy(dsl, module)

      _invalid ->
        {:error,
         Spark.Error.DslError.exception(
           message: "ai.client must resolve to an available module, got: #{inspect(client)}",
           path: [:ai, :client]
         )}
    end
  end

  defp validate_proxy(dsl, client) do
    model = Spark.Dsl.Verifier.get_option(dsl, [:ai], :model)
    options = Spark.Dsl.Verifier.get_option(dsl, [:ai], :llm_opts, [])

    if client == Aikido.AI.Proxy.Client || Aikido.AI.Model.proxy?(model) do
      with true <- is_nil(model) || match?({:ok, _}, Aikido.AI.Proxy.Config.validate(model)),
           :ok <- Aikido.AI.Proxy.RequestOptions.persisted(options) do
        :ok
      else
        _ ->
          {:error,
           Spark.Error.DslError.exception(
             message:
               "Proxy models require valid credential references and non-secret generation options",
             path: [:ai, :model]
           )}
      end
    else
      :ok
    end
  end
end
