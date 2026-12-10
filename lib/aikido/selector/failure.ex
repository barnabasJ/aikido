defmodule Aikido.Selector.Failure do
  @moduledoc """
  Contains selector failures without discarding native diagnostic values.

  Applications own redaction and logging of returned exceptions, throw/exit
  reasons and stack traces. Successful values and explicit errors pass through.
  """

  @type raised :: {:error, {:selector_raised, Exception.t(), Exception.stacktrace()}}
  @type failed ::
          {:error, {:selector_failed, :throw | :exit | :error, term(), Exception.stacktrace()}}

  @doc "Retain the original exception and stack trace."
  @spec raised(Exception.t(), Exception.stacktrace()) :: raised()
  def raised(exception, stacktrace), do: {:error, {:selector_raised, exception, stacktrace}}

  @doc "Retain a thrown or exited value with its kind and stack trace."
  @spec failed(:throw | :exit | :error, term(), Exception.stacktrace()) :: failed()
  def failed(kind, reason, stacktrace), do: {:error, {:selector_failed, kind, reason, stacktrace}}
end
