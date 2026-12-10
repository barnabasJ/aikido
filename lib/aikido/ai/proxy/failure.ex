defmodule Aikido.AI.Proxy.Failure do
  @moduledoc "Pure safe-only replay classification of normalized acceptance evidence."

  @doc "Only explicitly rejected capacity failures permit another proxy target call."
  def replay?(:rate_limited), do: true
  def replay?(:quota_exhausted), do: true
  def replay?(_), do: false

  @doc "Prior response activity makes an otherwise replayable stream failure ambiguous."
  def classify_stream(kind, true), do: if(replay?(kind), do: :uncertain, else: kind)
  def classify_stream(kind, false), do: kind

  @doc "Classify native terminal errors with explicit response-activity evidence, including protocol error codes."
  def stream_evidence(metadata, now) do
    {kind, cutoff} = evidence(metadata[:error], now)
    status = metadata[:status]

    kind =
      if kind == :uncertain && semantic_channel?(status) &&
           semantic_channel?(error_status(metadata[:error])),
         do: stream_code(metadata[:error_code]),
         else: kind

    {classify_stream(kind, metadata[:response_activity?] != false),
     cutoff || retry_after(metadata[:headers], now)}
  end

  @doc "Only recognized native protocol rejection codes establish rejected capacity."
  def stream_code(code)
      when code in ["rate_limit_exceeded", "rate_limit_error", "too_many_requests"],
      do: :rate_limited

  def stream_code(code) when code in ["insufficient_quota", "quota_exceeded"],
    do: :quota_exhausted

  def stream_code(_), do: :uncertain

  defp semantic_channel?(nil), do: true
  defp semantic_channel?(101), do: true
  defp semantic_channel?(status), do: status in 200..299

  defp error_status(%ReqLLM.Error.API.Stream{cause: cause}), do: error_status(cause)
  defp error_status(%{errors: [first | _]}), do: error_status(first)
  defp error_status(%{status: status}), do: status
  defp error_status(_), do: nil

  @doc "Classify explicit HTTP evidence; missing or ambiguous acceptance always stops."
  def classify(429, :rejected, :rate_limit), do: :rate_limited
  def classify(429, :rejected, :quota), do: :quota_exhausted
  def classify(status, _, _) when status in [401, 403], do: :authentication
  def classify(status, _, _) when status in [400, 404, 422], do: :invalid_request
  def classify(_, _, _), do: :uncertain
  @doc "Normalize SDK failures into bounded classification and explicit cooldown evidence."
  def evidence(%ReqLLM.Error.API.Stream{cause: cause}, now), do: evidence(cause, now)

  def evidence({:websocket_error_event, event}, _now) when is_map(event) do
    details = event["error"] || event
    code = if is_map(details), do: details["code"], else: nil
    {stream_code(code), nil}
  end

  def evidence(%{errors: [first | _]}, now), do: evidence(first, now)

  def evidence(%{status: status} = error, now) do
    code = Map.get(error, :provider_code)
    code = if code in ["insufficient_quota", "quota_exceeded"], do: :quota, else: :rate_limit

    {classify(status, if(status == 429, do: :rejected, else: :unknown), code),
     retry_after(Map.get(error, :headers), now)}
  end

  def evidence(_, _now), do: {:uncertain, nil}

  @doc "Parse Retry-After seconds or an HTTP date using supplied boundary time."
  def retry_after(headers, now) when is_map(headers), do: retry_after(Map.to_list(headers), now)

  def retry_after(headers, now) when is_list(headers) do
    value =
      Enum.find_value(headers, fn {key, value} ->
        if String.downcase(to_string(key)) == "retry-after", do: List.wrap(value) |> List.first()
      end)

    parse_retry_after(value, now)
  end

  def retry_after(_, _now), do: nil

  defp parse_retry_after(value, now) when is_binary(value) do
    case Integer.parse(value) do
      {seconds, ""} when seconds >= 0 ->
        now + seconds * 1000

      _ ->
        parse_http_date(value, now)
    end
  rescue
    _ -> nil
  end

  defp parse_retry_after(_, _now), do: nil
  @months ~w(Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec)
  defp parse_http_date(value, now) do
    case Regex.run(
           ~r/^[A-Za-z]{3}, (\d{2}) ([A-Za-z]{3}) (\d{4}) (\d{2}):(\d{2}):(\d{2}) GMT$/,
           value,
           capture: :all_but_first
         ) do
      [day, month, year, hour, minute, second] ->
        month = Enum.find_index(@months, &(&1 == month))

        with false <- is_nil(month),
             {:ok, date} <- Date.new(String.to_integer(year), month + 1, String.to_integer(day)),
             {:ok, time} <-
               Time.new(
                 String.to_integer(hour),
                 String.to_integer(minute),
                 String.to_integer(second)
               ),
             {:ok, timestamp} <- DateTime.new(date, time, "Etc/UTC") do
          max(now, DateTime.to_unix(timestamp, :millisecond))
        else
          _ -> nil
        end

      _ ->
        nil
    end
  end
end
