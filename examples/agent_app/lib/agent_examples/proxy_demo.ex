defmodule AgentExamples.ProxyDemo do
  @moduledoc "A native proxy example using this app's synthetic HTTP providers and credential references."
  alias Aikido.AI.Proxy

  @doc "Single, ordered-fallback or weighted sticky routes using synthetic providers."
  def configuration(base_url, mode) do
    targets =
      case mode do
        "fallback" ->
          [target(base_url, :primary), target(base_url, :backup)]

        "weighted" ->
          [
            Map.put(target(base_url, :fast), :weight, 1),
            Map.put(target(base_url, :backup), :weight, 3)
          ]

        _ ->
          [target(base_url, :backup)]
      end

    Proxy.Config.new!(%{
      id: "playground-synthetic-v1",
      name: "fast",
      targets: targets,
      policy: %{
        max_attempts: 2,
        timeout_ms: 15_000,
        routing: if(mode == "weighted", do: :weighted_sticky, else: :ordered)
      }
    })
  end

  defp target(base_url, id) do
    %{
      id: id,
      model: "openai:gpt-4o-mini",
      options: [base_url: "#{base_url}/#{id}"],
      credentials: %{resolver: AgentExamples.ProxyDemo.Credentials, reference: %{id: id}}
    }
  end

  @doc "Run through the same native request pipeline used by Proxy.Client in an AI agent."
  def run(base_url, mode, owner, observe) do
    request = "proxy-demo-#{System.unique_integer([:positive, :monotonic])}"
    handler = {__MODULE__, request}

    :ok =
      :telemetry.attach_many(
        handler,
        [[:req_llm, :request, :stop], [:req_llm, :request, :exception]],
        &__MODULE__.handle_request/4,
        {request, observe}
      )

    try do
      config = configuration(base_url, mode)

      options = [
        session_key: owner,
        scope: %{actor: %{id: owner}, tenant: "playground"},
        telemetry: [extra_metadata: %{proxy_demo_request: request}]
      ]

      with {:ok, response} <-
             Proxy.generate_text(config, "Demonstrate the configured route.", options) do
        if mode == "weighted" do
          Proxy.generate_text(
            config,
            "Continue the same session on its selected target.",
            Keyword.put(options, :affinity, Proxy.Affinity.from_response(response))
          )
        else
          {:ok, response}
        end
      end
    after
      :telemetry.detach(handler)
    end
  end

  @doc false
  def handle_request(
        _event,
        _measurements,
        %{extra_metadata: %{proxy_demo_request: request}, http_status: status},
        {request, observe}
      )
      when is_integer(status), do: observe.(%{status: status})

  def handle_request(_, _, _, _), do: :ok

  @doc "Synthetic provider responses; these fixtures never invoke another provider."
  def response("primary") do
    {429,
     %{
       error: %{
         type: "rate_limit_error",
         code: "rate_limit_exceeded",
         message: "Synthetic primary capacity limit"
       }
     }}
  end

  def response(id) when id in ["backup", "fast"] do
    {200,
     %{
       id: "proxy-demo-response",
       object: "response",
       model: "gpt-4o-mini",
       status: "completed",
       output: [
         %{
           type: "message",
           id: "proxy-demo-message",
           role: "assistant",
           content: [
             %{
               type: "output_text",
               text:
                 "The selected target answered using synthetic credentials. No live model was called.",
               annotations: []
             }
           ]
         }
       ],
       usage: %{input_tokens: 8, output_tokens: 12, total_tokens: 20}
     }}
  end

  def response(_), do: {404, %{error: %{message: "Unknown synthetic target"}}}
end
