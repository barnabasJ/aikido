defmodule Aikido.AiReact.Errors.RunDeadlineExceeded do
  @moduledoc "The caller's absolute whole-run deadline elapsed while the run was active."
  use Splode.Error, fields: [:deadline_at, :status], class: :api

  @impl Exception
  @spec message(error :: struct()) :: String.t()
  def message(error),
    do: "Run deadline #{error.deadline_at} elapsed while the run was #{error.status}."
end
