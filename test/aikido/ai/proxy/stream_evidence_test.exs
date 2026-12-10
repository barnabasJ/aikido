defmodule Aikido.AI.Proxy.StreamEvidenceTest do
  use ExUnit.Case, async: true
  alias Aikido.AI.Proxy.Failure

  test "only explicit rejected capacity without response activity permits replay" do
    metadata = %{
      error: %{status: 429},
      headers: [{"retry-after", "2"}],
      response_activity?: false
    }

    assert Failure.stream_evidence(metadata, 1000) == {:rate_limited, 3000}

    for activity <- [true, nil] do
      assert Failure.stream_evidence(%{metadata | response_activity?: activity}, 1000) ==
               {:uncertain, 3000}
    end
  end

  test "semantic codes cannot reinterpret a server failure as safe rejection" do
    for status <- [nil, 101, 200] do
      metadata = %{
        error: :protocol_error,
        error_code: "rate_limit_exceeded",
        status: status,
        response_activity?: false
      }

      assert Failure.stream_evidence(metadata, 0) == {:rate_limited, nil}

      assert Failure.stream_evidence(%{metadata | error: %{status: 500}}, 0) ==
               {:uncertain, nil}

      assert Failure.stream_evidence(%{metadata | status: 500}, 0) == {:uncertain, nil}
    end
  end

  test "native websocket rejection preserves conservative malformed and unknown handling" do
    for details <- ["malformed", %{"code" => "server_error"}, %{}] do
      error = {:websocket_error_event, %{"error" => details}}
      assert Failure.evidence(error, 0) == {:uncertain, nil}
    end

    error = {:websocket_error_event, %{"error" => %{"code" => "insufficient_quota"}}}
    assert Failure.evidence(error, 0) == {:quota_exhausted, nil}

    assert Failure.stream_evidence(%{error: error, response_activity?: true}, 0) ==
             {:uncertain, nil}
  end
end
