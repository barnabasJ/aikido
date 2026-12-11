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

    config = AgentExamples.ProxyDemo.configuration(base, "weighted")
    session = "explicit-weighted-targets"
    assert {:ok, _, key} = Aikido.AI.Proxy.Affinity.plan(config, session, nil, [])

    for target <- config.targets do
      affinity = Aikido.AI.Proxy.Affinity.new!(key: key, target_id: Atom.to_string(target.id))

      assert {:ok, response} =
               Aikido.AI.Proxy.generate_text(config, "Exercise each configured weighted target.",
                 session_key: session,
                 affinity: affinity,
                 scope: %{actor: %{id: "proxy-demo-test"}, tenant: "playground"}
               )

      assert %{target_id: id} = Aikido.AI.Proxy.Provenance.get(response)
      assert id == target.id
    end
  end
end
