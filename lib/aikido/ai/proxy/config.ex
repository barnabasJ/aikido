defmodule Aikido.AI.Proxy.Config do
  @moduledoc "Pinned, reference-only proxy configuration cast through native Ash types."
  use Ash.TypedStruct

  alias Aikido.AI.Proxy.{CredentialReference, Policy, Target}

  typed_struct do
    field :id, :string do
      description "Application supplied configuration revision; frozen for a logical request."
      default "default"
      allow_nil? false
    end

    field :name, :string do
      description "Optional logical model alias such as fast, separate from the configuration revision."
    end

    field :targets, {:array, Target} do
      description "Explicit targets in safe fallback order."
      allow_nil? false
      constraints min_length: 1
    end

    field :required_capabilities, {:array, :atom} do
      description "Capabilities every selected target must explicitly declare."
      default []
      allow_nil? false
    end

    field :policy, Policy do
      description "Single request budget and safe replay policy."
      default %Policy{}
      allow_nil? false
    end
  end

  @generation_options ~w(temperature max_tokens top_p top_k seed stop frequency_penalty presence_penalty reasoning_effort telemetry base_url provider_options output response_format)a
  @forbidden_keys ~w(api_key authorization token access_token refresh_token password secret client_secret api_token headers auth bearer credentials credential auth_mode auth_file service_account service_account_json oauth oauth_session extra_headers additional_headers http_headers)a

  @doc "Structural configuration identity, including target references and policy; never generated at runtime."
  def identity(config),
    do: {config.id, config.name, config.targets, config.policy, config.required_capabilities}

  @doc "Cast and validate configuration without resolving credentials or doing I/O."
  def validate(input), do: new(input)

  def new(input) do
    input = unstruct(input)

    with true <- known_fields?(input, __MODULE__),
         true <-
           Enum.all?(Map.get(input, :targets, Map.get(input, "targets", [])), fn target ->
             known_fields?(target, Target) &&
               known_fields?(
                 Map.get(target, :credentials, Map.get(target, "credentials", %{})),
                 CredentialReference
               )
           end),
         true <- known_fields?(Map.get(input, :policy, Map.get(input, "policy", %{})), Policy),
         {:ok, config} <- super(input),
         true <- Enum.uniq_by(config.targets, & &1.id) == config.targets,
         true <- Enum.all?(config.targets, &valid_target?/1) do
      {:ok, config}
    else
      _ ->
        {:error, Aikido.AI.Proxy.Errors.Configuration.exception(reason: :invalid_configuration)}
    end
  rescue
    _ -> {:error, Aikido.AI.Proxy.Errors.Configuration.exception(reason: :invalid_configuration)}
  end

  defp known_fields?(value, module) when is_map(value) and not is_struct(value) do
    allowed =
      module.__struct__() |> Map.delete(:__struct__) |> Map.keys() |> Enum.map(&to_string/1)

    Enum.all?(Map.keys(value), fn key ->
      (is_atom(key) || is_binary(key)) && to_string(key) in allowed
    end)
  end

  defp known_fields?(_, _), do: false

  defp valid_target?(%Target{} = target) do
    is_binary(target.model) &&
      Regex.match?(~r/^[a-z][a-z0-9_]*:[a-zA-Z0-9][a-zA-Z0-9_.\/-]*$/, target.model) &&
      Keyword.keyword?(target.options) &&
      Enum.all?(target.options, fn {key, value} ->
        key in @generation_options && safe_option?(key, value)
      end) && valid_reference?(target.credentials)
  end

  @doc "Validate non-secret generation data, including authentication-free endpoint URLs."
  def safe_option?(:base_url, value) when is_binary(value) do
    uri = URI.parse(value)

    uri.scheme in ["http", "https"] && is_binary(uri.host) &&
      is_nil(uri.userinfo) && is_nil(uri.query) && is_nil(uri.fragment)
  end

  def safe_option?(:base_url, _), do: false
  def safe_option?(_key, value), do: option_data?(value)

  defp option_data?(value) when is_list(value) do
    if Keyword.keyword?(value),
      do: value |> Map.new() |> option_data?(),
      else: Enum.all?(value, &option_data?/1)
  end

  defp option_data?(value) when is_map(value) and not is_struct(value),
    do:
      Enum.all?(value, fn {key, item} ->
        reference_data?(%{key => nil}) &&
          if(String.downcase(to_string(key)) == "base_url",
            do: safe_option?(:base_url, item),
            else: option_data?(item)
          )
      end)

  defp option_data?(value), do: reference_data?(value)

  defp valid_reference?(%CredentialReference{resolver: resolver, reference: reference}) do
    is_atom(resolver) && resolver not in [nil, true, false] && reference_data?(reference)
  end

  defp valid_reference?(_), do: false

  @doc "Whether reference data is serializable and contains no authentication fields or runtime handles."
  def reference_data?(value) when is_binary(value) or is_number(value) or is_atom(value), do: true
  def reference_data?(value) when is_list(value), do: Enum.all?(value, &reference_data?/1)

  def reference_data?(value) when is_map(value) and not is_struct(value) do
    Enum.all?(value, fn {key, item} ->
      (is_atom(key) || is_binary(key)) &&
        String.downcase(to_string(key)) not in Enum.map(@forbidden_keys, &to_string/1) &&
        reference_data?(item)
    end)
  end

  def reference_data?(_), do: false

  defp unstruct(%module{} = value)
       when module in [__MODULE__, Target, Policy, CredentialReference],
       do: value |> Map.from_struct() |> unstruct()

  defp unstruct(value) when is_map(value) and not is_struct(value),
    do: Map.new(value, fn {key, item} -> {key, unstruct(item)} end)

  defp unstruct(value) when is_list(value), do: Enum.map(value, &unstruct/1)
  defp unstruct(input), do: input
end
