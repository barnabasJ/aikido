defmodule Aikido.AiReact.Errors.RunBusy do
  @moduledoc "A ReAct run is already in `:setup` or `:running`, so a concurrent ask was rejected."
  use Splode.Error, fields: [:status, :request_id], class: :invalid

  @type t :: %__MODULE__{
          status: Aikido.AiReact.Types.Status.t() | nil,
          request_id: term(),
          splode: module() | nil,
          bread_crumbs: [String.t()],
          vars: keyword(),
          path: [atom() | String.t() | integer()],
          stacktrace: Splode.Stacktrace.t() | nil,
          class: :invalid
        }

  @impl Exception
  @spec message(error :: struct()) :: String.t()
  def message(%{status: status, request_id: request_id})
      when not is_nil(status) and not is_nil(request_id) do
    "Cannot start a new AI run while another run is #{status} (request_id: #{request_id}). " <>
      "Wait for the active run to finish, queue a message, or cancel it before starting another run."
  end

  def message(%{status: status}) when not is_nil(status) do
    "Cannot start a new AI run while another run is #{status}. " <>
      "Wait for the active run to finish, queue a message, or cancel it before starting another run."
  end

  def message(_error) do
    "Cannot start a new AI run while another run is already active. " <>
      "Wait for the active run to finish, queue a message, or cancel it before starting another run."
  end
end

defimpl AshAi.ToToolError, for: Aikido.AiReact.Errors.RunBusy do
  @impl AshAi.ToToolError
  @spec to_tool_error(error :: Aikido.AiReact.Errors.RunBusy.t()) :: String.t()
  def to_tool_error(error), do: Exception.message(error)
end

defimpl AshLua.Error, for: Aikido.AiReact.Errors.RunBusy do
  @impl AshLua.Error
  @spec to_error(error :: Aikido.AiReact.Errors.RunBusy.t()) :: map()
  def to_error(error) do
    vars =
      %{status: error.status, request_id: error.request_id}
      |> Enum.reject(fn {_key, value} -> is_nil(value) end)
      |> Map.new()

    %{
      code: "ai_run_busy",
      message: Exception.message(error),
      short_message: "AI run is busy",
      fields: [],
      vars: vars
    }
  end
end
