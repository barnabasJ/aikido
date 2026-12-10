defmodule Aikido.ProviderRequestFailedTest do
  use ExUnit.Case, async: true

  alias Aikido.AiReact.Errors.ProviderRequestFailed

  test "checkpointed errors predating the cause field still format through native protocols" do
    errors = [
      ProviderRequestFailed.exception(cause_type: ReqLLM.Error.API.Request, status: 429),
      Aikido.AiReact.Errors.ModelPreparationFailed.exception(
        resource: __MODULE__,
        action: :prepare,
        cause_type: Ash.Error.Forbidden
      )
    ]

    for error <- errors do
      legacy = Map.delete(error, :cause)
      assert is_binary(legacy.__struct__.message(legacy))
      assert is_binary(AshAi.ToToolError.to_tool_error(legacy))
      assert is_map(AshLua.Error.to_error(legacy))
    end
  end

  test "public conversion retains identifier-shaped parameter names from raw and nested errors" do
    for name <- [:model, "max_tokens", String.duplicate("p", 64)] do
      raw =
        ReqLLM.Error.Invalid.Parameter.exception(
          parameter: name,
          vars: [value: "PRIVATE-VALUE-OR-BODY", response_body: "PRIVATE-VALUE-OR-BODY"]
        )

      nested = ReqLLM.Error.Invalid.exception(errors: [raw])
      outer = ReqLLM.Error.API.exception(errors: [nested])

      for reason <- [raw, nested, outer] do
        error = ProviderRequestFailed.from_reason(reason)
        assert error.cause_type == ReqLLM.Error.Invalid.Parameter
        assert Map.get(error, :parameter) == to_string(name)
        assert Exception.message(error) =~ "Parameter: #{name}."
        assert AshLua.Error.to_error(error).vars.parameter == to_string(name)
        assert error.cause === reason
        assert Exception.message(error) =~ "PRIVATE-VALUE-OR-BODY"
      end
    end
  end

  test "unstructured parameter names retain the native cause alongside normalized classification" do
    private = "PRIVATE-VALUE-OR-BODY"

    for name <- [
          nil,
          "",
          " model",
          "model ",
          "model\n",
          "model=value",
          "Invalid parameter: #{private}",
          "provider_options[:auth_mode]",
          String.duplicate("p", 65),
          "pаrameter",
          123,
          true,
          false,
          %{value: private},
          [private],
          self()
        ] do
      raw =
        ReqLLM.Error.Invalid.Parameter.exception(
          parameter: name,
          vars: [value: private, response_body: private, headers: %{authorization: private}]
        )

      for reason <- [raw, ReqLLM.Error.Invalid.exception(errors: [raw])] do
        error = ProviderRequestFailed.from_reason(reason)
        assert error.cause_type == ReqLLM.Error.Invalid.Parameter
        assert Map.get(error, :parameter) == nil
        refute Map.has_key?(AshLua.Error.to_error(error).vars, :parameter)
        assert inspect(error, limit: :infinity) =~ private
        assert Exception.message(error) =~ private
        assert AshAi.ToToolError.to_tool_error(error) =~ private
        assert inspect(AshLua.Error.to_error(error), limit: :infinity) =~ private
      end
    end
  end

  test "actual HTTP and timeout causes keep their existing typed details and guidance" do
    private = "PRIVATE-RESPONSE-BODY"

    for status <- [200, 401, 429, 503] do
      error =
        ReqLLM.Error.API.Response.exception(
          status: status,
          reason: private,
          response_body: %{secret: private}
        )
        |> ProviderRequestFailed.from_reason()

      assert error.cause_type == ReqLLM.Error.API.Response
      assert error.status == status
      assert Map.get(error, :parameter) == nil
      assert Exception.message(error) =~ "HTTP #{status}"
      assert inspect(error, limit: :infinity) =~ private
      assert Exception.message(error) =~ private
    end

    error =
      ReqLLM.Error.API.Timeout.exception(kind: :receive, timeout: 20_000)
      |> ProviderRequestFailed.from_reason()

    assert error.timeout_phase == :receive
    assert error.timeout_ms == 20_000
    assert ProviderRequestFailed.code(error) == "provider_timeout"
    assert Exception.message(error) =~ "20000ms (receive)"
    assert Map.get(error, :parameter) == nil
  end

  test "unknown reasons and already normalized application errors pass through unchanged" do
    for reason <- [
          :timeout,
          {:unknown, %{private: "private"}},
          %{unknown: "value"},
          "application-authored",
          RuntimeError.exception("application failure"),
          ProviderRequestFailed.exception(status: 429)
        ] do
      assert ProviderRequestFailed.from_reason(reason) === reason
    end
  end

  test "known transport causes retain original errors without inventing a timeout phase" do
    cause = Req.TransportError.exception(reason: :timeout)

    raw =
      ReqLLM.Error.API.Request.exception(
        cause: cause,
        reason: "PRIVATE-TRANSPORT-TEXT",
        request_body: "PRIVATE-REQUEST"
      )

    for original <- [cause, raw] do
      error = ProviderRequestFailed.from_reason(original)
      assert error.transport_type == Req.TransportError
      assert error.transport_reason == :timeout
      assert error.timeout_phase == nil
      assert error.status == nil
      assert error.cause === original
      assert AshLua.Error.to_error(error).vars.transport_reason == :timeout
    end

    unknown =
      ReqLLM.Error.API.Stream.exception(reason: "PRIVATE-UNKNOWN")
      |> ProviderRequestFailed.from_reason()

    assert unknown.cause_type == ReqLLM.Error.API.Stream
    assert unknown.transport_type == nil
    assert unknown.transport_reason == nil
    assert unknown.status == nil
  end
end
