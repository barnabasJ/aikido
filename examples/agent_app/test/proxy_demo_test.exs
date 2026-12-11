defmodule AgentExamples.ProxyDemoTest do
  use ExUnit.Case, async: false
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  @endpoint AgentExamplesWeb.Endpoint

  test "the playground exposes both configured route choices and their source" do
    conn = build_conn() |> Plug.Test.init_test_session(%{"browser_id" => "proxy-demo-test"})
    {:ok, view, html} = live(conn, "/examples/proxy")
    assert has_element?(view, "#start-form")
    assert has_element?(view, "option[value=single]")
    assert has_element?(view, "option[value=fallback]")
    assert has_element?(view, "option[value=weighted]")
    assert html =~ "No provider account is needed"
    assert html =~ "AgentExamples.ProxyDemo"
    assert has_element?(view, "#definitions")
  end

  test "the runnable demo observes actual local HTTP 429 then 200 without a provider account" do
    http =
      start_supervised!({Bandit, plug: AgentExamplesWeb.Endpoint, port: 0, ip: {127, 0, 0, 1}})

    {:ok, {_, port}} = ThousandIsland.listener_info(http)
    base = "http://127.0.0.1:#{port}/proxy-demo"
    observer = self()
    observe = fn %{status: status} -> send(observer, {:response_status, status}) end

    assert {:ok, response} =
             AgentExamples.ProxyDemo.run(base, "fallback", "proxy-demo-test", observe)

    assert ReqLLM.Response.text(response) =~ "No live model was called"
    assert_receive {:response_status, 429}
    assert_receive {:response_status, 200}
    refute_receive {:response_status, _}

    assert {:ok, _} = AgentExamples.ProxyDemo.run(base, "single", "proxy-demo-test", observe)
    assert_receive {:response_status, 200}
    refute_receive {:response_status, _}

    assert {:ok, response} =
             AgentExamples.ProxyDemo.run(base, "weighted", "proxy-demo-test", observe)

    assert_receive {:response_status, 200}
    assert_receive {:response_status, 200}
    refute_receive {:response_status, _}
    assert %Aikido.AI.Proxy.Affinity{} = Aikido.AI.Proxy.Affinity.from_response(response)
  end
end
