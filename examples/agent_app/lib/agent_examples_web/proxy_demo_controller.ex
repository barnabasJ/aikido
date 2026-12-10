defmodule AgentExamplesWeb.ProxyDemoController do
  @moduledoc "Synthetic provider fixtures for the proxy playground; never an HTTP proxy adapter."
  use Phoenix.Controller, formats: [:json]

  def respond(conn, %{"target" => target}) do
    {status, body} = AgentExamples.ProxyDemo.response(target)
    conn = if status == 429, do: put_resp_header(conn, "retry-after", "30"), else: conn
    conn |> put_status(status) |> json(body)
  end
end
