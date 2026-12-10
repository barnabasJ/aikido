defmodule Aikido.AI.Proxy.Errors.RequestFailed do
  @moduledoc "Proxy routing failure retaining the original transient diagnostic cause."
  use Splode.Error,
    fields: [:request_id, :result, :failure_kind, :attempt, :target_id, :cause],
    class: :invalid

  def message(error),
    do:
      "Proxy request #{error.request_id} ended with #{error.result}#{if error.failure_kind, do: " (#{error.failure_kind})", else: ""}." <>
        cause_message(error.cause)

  defp cause_message(nil), do: ""
  defp cause_message(cause) when is_exception(cause), do: " " <> Exception.message(cause)
  defp cause_message(cause), do: " " <> inspect(cause)
end
