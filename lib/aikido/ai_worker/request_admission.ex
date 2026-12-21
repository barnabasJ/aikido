defmodule Aikido.AiWorker.RequestAdmission do
  @moduledoc "Processes one inner AI request outside the worker mailbox and reports confirmed native rejection."

  alias Aikido.AiReact.Errors.RunBusy

  @doc "Return no settlement for accepted requests or ambiguous transport failure."
  def request(pid, ask, correlation) do
    case Aikido.Signal.materialize(ask) do
      {:ok, signal} -> process_request(pid, signal, correlation)
      {:error, _invalid} -> rejected(correlation, :invalid)
    end
  catch
    :exit, _reason -> {:signals, []}
  end

  defp process_request(pid, ask, correlation) do
    case Aikido.AgentServer.call(pid, ask, fn _runtime -> {:ok, :accepted} end) do
      {:error, %Ash.Error.Forbidden{}} -> rejected(correlation, :forbidden, ask)
      {:error, %Ash.Error.Invalid{} = invalid} -> rejected(correlation, failure_for(invalid), ask)
      {:error, %Ash.Error.Framework{}} -> rejected(correlation, :runtime, ask)
      {:error, %Ash.Error.Unknown{}} -> rejected(correlation, :runtime, ask)
      _accepted_or_ambiguous -> {:signals, []}
    end
  end

  # A typed busy rejection shares the invalid class with input failures.
  # It keeps the worker's public `:runtime` label and its useful failure reason.
  defp failure_for(%Ash.Error.Invalid{errors: errors}) do
    if Enum.any?(errors, &match?(%RunBusy{}, &1)), do: :runtime, else: :invalid
  end

  defp rejected(correlation, failure, ask) do
    correlation
    |> rejected(failure)
    |> Aikido.Signal.put_ctx(Aikido.Signal.ctx(ask))
  end

  defp rejected(correlation, failure) do
    correlation
    |> Map.take([:task_id, :member, :attempt])
    |> Map.put(:failure, failure)
    |> Aikido.AiWorker.Signals.RequestRejected.new!()
  end
end
