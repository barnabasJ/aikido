defmodule AgentExamplesWeb.ProxyLive do
  @moduledoc "Try ordered fallback or weighted sticky sessions with synthetic local providers."
  use Phoenix.LiveView, layout: false
  import AgentExamplesWeb.Components, only: [shell: 1, flow: 1]
  import AgentExamplesWeb.Components.SourceDefinitions, only: [source_definitions: 1]
  on_mount({AgentExamplesWeb.Components.SourceDefinitions, :default})

  def mount(_params, %{"browser_id" => owner}, socket) do
    example = AgentExamples.Catalog.find("proxy")

    {:ok,
     assign(socket,
       owner: owner,
       example: example,
       mode: "fallback",
       running: false,
       result: nil,
       provenance: nil,
       error: nil,
       statuses: [],
       definitions: AgentExamples.Source.for_example(example)
     )}
  end

  def handle_event("start", %{"mode" => mode}, socket)
      when mode in ["single", "fallback", "weighted"] do
    observer = self()
    owner = socket.assigns.owner
    port = AgentExamplesWeb.Endpoint.config(:http)[:port]
    base_url = "http://127.0.0.1:#{port}/proxy-demo"

    {:noreply,
     socket
     |> assign(running: true, mode: mode, result: nil, provenance: nil, error: nil, statuses: [])
     |> start_async(:proxy_request, fn ->
       AgentExamples.ProxyDemo.run(base_url, mode, owner, fn %{status: status} ->
         send(observer, {:proxy_status, status})
       end)
     end)}
  end

  def handle_info({:proxy_status, status}, socket),
    do: {:noreply, update(socket, :statuses, &(&1 ++ [status]))}

  def handle_async(:proxy_request, {:ok, {:ok, response}}, socket),
    do:
      {:noreply,
       assign(socket,
         running: false,
         result: ReqLLM.Response.text(response),
         provenance: Aikido.AI.Proxy.Provenance.get(response)
       )}

  def handle_async(:proxy_request, {:ok, {:error, reason}}, socket),
    do: {:noreply, assign(socket, running: false, error: error_message(reason))}

  def handle_async(:proxy_request, {:exit, _}, socket),
    do: {:noreply, assign(socket, running: false, error: "The request was interrupted.")}

  defp error_message(reason) when is_exception(reason), do: Exception.message(reason)
  defp error_message(_), do: "The configured route could not complete."

  def render(assigns) do
    ~H"""
    <.shell active="proxy">
      <header class="hero">
        <div class="eyebrow">NATIVE MODEL ROUTING</div>
        <h1>{@example.title}</h1>
        <p>{@example.description}</p>
        <p>No provider account is needed. Both endpoints and all credentials are synthetic.</p>
      </header>
      <.flow steps={@example.flow} />
      <section class="panel">
        <h2>Try a configured route</h2>
        <form id="start-form" phx-submit="start">
          <label for="proxy-mode">Targets</label>
          <select id="proxy-mode" name="mode" disabled={@running}>
            <option value="single" selected={@mode == "single"}>One target — backup succeeds</option>
            <option value="fallback" selected={@mode == "fallback"}>
              Ordered fallback — primary returns 429, backup succeeds
            </option>
            <option value="weighted" selected={@mode == "weighted"}>
              Weighted sticky session — two calls keep the same target (1:3 weights)
            </option>
          </select>
          <button type="submit" disabled={@running}>{if @running,
            do: "Running…",
            else: "Run proxy example"}</button>
        </form>
        <p id="proxy-responses">Observed HTTP responses: {Enum.join(@statuses, " → ")}</p>
        <p id="proxy-result" role="status">{@result}</p>
        <p :if={@provenance} id="proxy-provenance">
          Logical model: {@provenance.proxy_name}. Produced by: {@provenance.provider}:{@provenance.selected_model}, target {@provenance.target_id}, attempt {@provenance.attempt}.
        </p>
        <p :if={@error} role="alert">{@error}</p>
        <p class="muted">
          Weighted sessions assign new conversations by relative weights and retain their successful target across calls. The proxy resolves the selected credential before each attempt. The primary requests a 30-second wait, above the five-second threshold, so a ready backup is preferred. Shorter waits retain the current model. A single budget and deadline cover the route. Authentication and uncertain failures stop.
        </p>
      </section>
      <.source_definitions definitions={@definitions} />
    </.shell>
    """
  end
end
