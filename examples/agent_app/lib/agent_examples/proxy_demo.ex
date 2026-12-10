defmodule AgentExamples.ProxyDemo do
  @moduledoc "A native proxy example using this app's synthetic HTTP providers and credential references."
  alias Aikido.AI.Proxy

  @doc "One successful target, or an explicit primary-then-backup route."
  def configuration(base_url, mode) do
    targets =
      if mode == "fallback",
        do: [target(base_url, :primary), target(base_url, :backup)],
        else: [target(base_url, :backup)]

    Proxy.Config.new!(%{
      id: "playground-synthetic-v1",
      name: "fast",
      targets: targets,
      policy: %{max_attempts: 2, timeout_ms: 15_000}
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
      Proxy.generate_text(configuration(base_url, mode), "Demonstrate the configured route.",
        scope: %{actor: %{id: owner}, tenant: "playground"},
        telemetry: [extra_metadata: %{proxy_demo_request: request}]
      )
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

  def response("backup") do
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
                 "The configured backup answered using synthetic credentials. No live model was called.",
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
