defmodule AikidoTest.AshTest do
  use AikidoTest.Case, async: false

  setup do
    start_supervised!(
      {Aikido, name: AikidoTest.AshFixtures.Instance, durable: AikidoTest.Case.durable_options()}
    )

    :ok
  end

  test "duplicate workflow activation reports its stable ID instead of its PID" do
    id = "workflow/42/review"
    assert {:ok, _reference} = AikidoTest.AshFixtures.Domain.counter_start(%{id: id})
    assert {:error, error} = AikidoTest.AshFixtures.Domain.counter_start(%{id: id})
    message = Exception.message(error)
    assert message =~ id
    refute message =~ "#PID"
  end

  test "generic commands accept IDs and PIDs and return compact receipts" do
    Code.ensure_loaded!(AikidoTest.AshFixtures.Domain)
    assert function_exported?(AikidoTest.AshFixtures.Domain, :counter_start, 1)
    assert function_exported?(AikidoTest.AshFixtures.Domain, :counter_add, 2)
    refute function_exported?(AikidoTest.AshFixtures.Domain, :start_counter, 1)
    refute function_exported?(AikidoTest.AshFixtures.Domain, :add_counter, 2)

    for resource <- [AikidoTest.AshFixtures.Counter, AikidoTest.AshFixtures.Team] do
      assert resource
             |> Ash.Resource.Info.actions()
             |> Enum.filter(& &1.public?)
             |> Enum.all?(&(&1.type == :action))
    end

    assert {:ok, reference} =
             AikidoTest.AshFixtures.Domain.counter_start(%{id: "receipt", count: 2})

    assert Map.keys(reference) |> Enum.sort() == [:id, :pid, :resource]
    assert reference.resource == AikidoTest.AshFixtures.Counter
    assert is_pid(reference.pid)

    assert {:ok, receipt} =
             AikidoTest.AshFixtures.Domain.counter_add(reference.id, %{amount: "3"})

    assert receipt.status == :processed
    assert is_binary(receipt.signal_id)
    refute Map.has_key?(receipt, :count)

    assert {:ok, %{count: 5}} =
             AikidoTest.AshFixtures.Domain.counter_inspect(receipt, %{fields: [:count]})

    assert {:ok, next} = AikidoTest.AshFixtures.Domain.counter_add(reference.pid, %{amount: 1})
    assert next.id == reference.id
    assert next.signal_id != receipt.signal_id

    assert {:ok, %{count: 6}} =
             AikidoTest.AshFixtures.Domain.counter_inspect(reference.id, %{fields: [:count]})

    assert {:error, _} = AikidoTest.AshFixtures.Domain.composed_increment(reference.pid, %{})
    assert {:error, _} = AikidoTest.AshFixtures.Domain.counter_add(123, %{amount: 1})

    assert {:ok, %{id: "receipt", status: :stopped}} =
             AikidoTest.AshFixtures.Domain.counter_stop(reference.id)

    assert {:error, _} = AikidoTest.AshFixtures.Domain.counter_inspect(reference.id)
  end

  test "domain starts share the runtime's durable supervisor and do not link the caller" do
    instance = AikidoTest.AshFixtures.Instance
    runtime = Process.whereis(instance)
    children = Supervisor.which_children(runtime)
    durable = Aikido.durable_supervisor_name(instance)
    dynamic = DurableServer.Supervisor.get_dynamic_supervisor(durable)

    first = AikidoTest.AshFixtures.Domain.counter_start!(%{id: "shared-first"})
    second = AikidoTest.AshFixtures.Domain.counter_start!(%{id: "shared-second"})

    assert Supervisor.which_children(runtime) == children
    supervised = DynamicSupervisor.which_children(dynamic) |> Enum.map(&elem(&1, 1))
    assert first.pid in supervised
    assert second.pid in supervised

    {:links, links} = Process.info(self(), :links)
    refute first.pid in links
    refute second.pid in links

    assert {:ok, %{status: :stopped}} = AikidoTest.AshFixtures.Domain.counter_stop(first)
    assert Process.alive?(second.pid)
    assert Process.alive?(runtime)
    assert {:ok, %{status: :stopped}} = AikidoTest.AshFixtures.Domain.counter_stop(second)
  end

  test "agent extension leaves the native data layer independent of process actions" do
    resource = AikidoTest.AshFixtures.GeneratedCounter
    assert Ash.DataLayer.data_layer(AikidoTest.AshFixtures.Counter) == Ash.DataLayer.Simple
    assert Ash.DataLayer.data_layer(resource) == Ash.DataLayer.Ets
    refute function_exported?(Aikido.Agent.Extension, :can?, 2)
    refute function_exported?(Aikido.Agent.Extension, :resource_to_query, 2)

    reference =
      AikidoTest.AshFixtures.Domain.generated_counter_start!(%{id: "custom-layer", count: 3})

    assert {:ok, ^resource} = Aikido.AgentServer.state(reference.pid, &{:ok, &1.agent_module})

    query = Ash.DataLayer.resource_to_query(resource, AikidoTest.AshFixtures.Domain)
    assert {:ok, []} = Ash.DataLayer.run_query(query, resource)

    assert {:ok, _} =
             AikidoTest.AshFixtures.Domain.generated_counter_add(reference.id, %{amount: 2})

    assert [%{id: "custom-layer", count: 5}] =
             AikidoTest.AshFixtures.Domain.generated_counter_list!(%{filter: [count: 5]})

    assert {:ok, %{status: :stopped}} =
             AikidoTest.AshFixtures.Domain.generated_counter_stop(reference.id)
  end

  test "schema declarations become real Ash attributes" do
    count = Ash.Resource.Info.attribute(AikidoTest.AshFixtures.Counter, :count)
    assert count.type == Ash.Type.Integer
    assert count.default == 0
    assert count.allow_nil? == false
    assert count.public?
    refute Ash.Resource.Info.attribute(AikidoTest.AshFixtures.Counter, :state)

    assert {:ok, counter} =
             snapshot_result(
               AikidoTest.AshFixtures.Domain.counter_start(%{id: "attribute-cast", count: "4"})
             )

    assert counter.count == 4

    assert {:error, %Ash.Error.Invalid{errors: errors}} =
             snapshot_result(AikidoTest.AshFixtures.Domain.counter_start(%{count: nil}))

    assert Enum.any?(errors, &match?(%Ash.Error.Changes.Required{field: :count}, &1))

    assert {:error, _} =
             snapshot_result(AikidoTest.AshFixtures.Domain.counter_start(%{count: "invalid"}))

    assert [%AikidoTest.AshFixtures.Counter{count: 4}] =
             AikidoTest.AshFixtures.Domain.counter_list!(%{filter: [count: 4]})
  end

  test "signal targets generate typed generic command arguments without an actions block" do
    resource = AikidoTest.AshFixtures.GeneratedCounter
    action = Ash.Resource.Info.action(resource, :add)

    assert [
             %{
               name: :amount,
               type: Ash.Type.Integer,
               allow_nil?: false,
               default: 2,
               description: "Amount to add",
               constraints: constraints
             }
           ] = Enum.reject(action.arguments, &(&1.name == :agent))

    assert constraints[:min] == 1
    record = snapshot_result(AikidoTest.AshFixtures.Domain.generated_counter_start!())

    assert {:ok, %{count: 3} = record} =
             snapshot_result(
               AikidoTest.AshFixtures.Domain.generated_counter_add(record, %{amount: "3"})
             )

    assert {:ok, %{count: 5} = record} =
             snapshot_result(AikidoTest.AshFixtures.Domain.generated_counter_add(record, %{}))

    assert {:error, %Ash.Error.Invalid{}} =
             snapshot_result(
               AikidoTest.AshFixtures.Domain.generated_counter_add(record, %{amount: 0})
             )

    assert {:error, %Ash.Error.Invalid{errors: errors}} =
             snapshot_result(
               AikidoTest.AshFixtures.Domain.generated_counter_add(record, %{amount: nil})
             )

    assert Enum.any?(errors, &match?(%Ash.Error.Changes.Required{field: :amount}, &1))

    assert {:ok, %{count: 9}} =
             snapshot_result(
               AikidoTest.AshFixtures.Domain.generated_counter_with_data(record, %{amount: "4"})
             )

    assert {:ok, %{status: :stopped}} =
             AikidoTest.AshFixtures.Domain.generated_counter_stop(record)
  end

  test "resource agents reuse their attributes without a generated schema resource" do
    resource = AikidoTest.AshFixtures.Counter
    assert Ash.Resource.Info.attribute(resource, :count).type == Ash.Type.Integer
    refute Code.ensure_loaded?(Module.concat(resource, Runtime))

    assert {:ok, record} =
             snapshot_result(AikidoTest.AshFixtures.Domain.counter_start(%{id: "native-default"}))

    assert record.count == 0

    assert {:ok, updated} =
             snapshot_result(
               AikidoTest.AshFixtures.Domain.counter_increment(record, %{amount: 2})
             )

    assert updated.count == 2
  end

  test "the default runtime needs no instance option" do
    start_supervised!({Aikido, durable: AikidoTest.Case.durable_options()})

    assert {:ok, record} =
             snapshot_result(AikidoTest.AshFixtures.Domain.default_counter_start(%{count: "5"}))

    assert record.count == 5
    assert record.origin == "local"

    assert {:error, _} =
             snapshot_result(
               AikidoTest.AshFixtures.Domain.default_counter_start(%{origin: "override"})
             )

    assert is_pid(AikidoTest.Case.agent_pid(Aikido.Default, record.id))

    assert {:error, _} =
             snapshot_result(AikidoTest.AshFixtures.Domain.default_counter_start(%{count: -1}))

    assert {:ok, %{status: :stopped}} = AikidoTest.AshFixtures.Domain.default_counter_stop(record)
  end

  test "domain interfaces drive the complete process lifecycle" do
    assert {:ok, counter} =
             snapshot_result(
               AikidoTest.AshFixtures.Domain.counter_start(%{id: "counter", count: 4})
             )

    assert counter.count == 4

    assert {:ok, updated} =
             snapshot_result(
               AikidoTest.AshFixtures.Domain.counter_increment(counter, %{amount: 3})
             )

    assert updated.count == 7
    assert {:ok, [read]} = AikidoTest.AshFixtures.Domain.counter_list()
    assert read.count == 7
    pid = AikidoTest.Case.agent_pid(AikidoTest.AshFixtures.Instance, "counter")
    ref = Process.monitor(pid)
    assert {:ok, %{status: :stopped}} = AikidoTest.AshFixtures.Domain.counter_stop(updated)
    assert_receive {:DOWN, ^ref, :process, ^pid, _}
    assert {:ok, []} = AikidoTest.AshFixtures.Domain.counter_list()
  end

  test "read filters, sorts, limits and offsets use live snapshots" do
    for id <- ["a", "b", "c"] do
      assert {:ok, _} = snapshot_result(AikidoTest.AshFixtures.Domain.counter_start(%{id: id}))
    end

    assert {:ok, [%AikidoTest.AshFixtures.Counter{id: "a"}]} =
             AikidoTest.AshFixtures.Domain.counter_list(%{
               filter: [id: [not_eq: "b"]],
               sort: [id: :desc],
               offset: 1,
               limit: 1
             })
  end

  test "embedded Ash slice actions apply state through the signal pipeline" do
    assert {:ok, composed} =
             snapshot_result(AikidoTest.AshFixtures.Domain.composed_start(%{id: "composed"}))

    assert composed.counter.count == 0

    assert {:ok, updated} =
             snapshot_result(
               AikidoTest.AshFixtures.Domain.composed_increment(composed, %{data: %{amount: 5}})
             )

    assert updated.counter.count == 5
    assert {:ok, []} = AikidoTest.AshFixtures.Domain.counter_list()
    assert {:ok, [_]} = AikidoTest.AshFixtures.Domain.composed_list()
  end

  test "duplicate creation and missing process updates return errors" do
    assert {:ok, counter} =
             snapshot_result(AikidoTest.AshFixtures.Domain.counter_start(%{id: "duplicate"}))

    assert {:error, _} =
             snapshot_result(AikidoTest.AshFixtures.Domain.counter_start(%{id: "duplicate"}))

    assert {:ok, %{status: :stopped}} = AikidoTest.AshFixtures.Domain.counter_stop(counter)

    assert {:error, _} =
             snapshot_result(
               AikidoTest.AshFixtures.Domain.counter_increment(counter, %{data: %{amount: 1}})
             )
  end

  test "team start activates members, send delivers a signal, and stop shuts down children" do
    assert {:ok, team} = snapshot_result(AikidoTest.AshFixtures.Domain.team_start(%{id: "team"}))
    worker = team.team.members.worker
    reviewer = team.team.members.reviewer
    assert is_pid(worker)
    assert is_pid(reviewer)

    assert {:ok, %{count: 2}} =
             Aikido.AgentServer.state(worker, fn s -> {:ok, s.agent.state.state} end)

    assert {:ok, subscription} =
             Aikido.AgentServer.subscribe(
               worker,
               "counter.increment",
               fn s -> {:ok, s.agent.state.state.count} end,
               once: true
             )

    assert {:ok, _} =
             snapshot_result(
               AikidoTest.AshFixtures.Domain.team_send(team, %{
                 member: :worker,
                 type: "counter.increment",
                 payload: %{amount: 4}
               })
             )

    assert_receive {:aikido_subscription, ^subscription, %{result: {:ok, 6}}}
    worker_ref = Process.monitor(worker)
    reviewer_ref = Process.monitor(reviewer)
    assert {:ok, %{status: :stopped}} = AikidoTest.AshFixtures.Domain.team_stop(team)
    assert_receive {:DOWN, ^worker_ref, :process, ^worker, _}
    assert_receive {:DOWN, ^reviewer_ref, :process, ^reviewer, _}
  end

  test "typed Ash action arguments are validated before producing a signal" do
    assert {:ok, counter} =
             snapshot_result(AikidoTest.AshFixtures.Domain.counter_start(%{id: "typed"}))

    assert {:ok, updated} =
             snapshot_result(AikidoTest.AshFixtures.Domain.counter_add(counter, %{amount: "3"}))

    assert updated.count == 3

    assert {:error, _} =
             snapshot_result(
               AikidoTest.AshFixtures.Domain.counter_add(updated, %{amount: "invalid"})
             )

    assert {:ok, [read]} = AikidoTest.AshFixtures.Domain.counter_list()
    assert read.count == 3
  end

  test "an empty signal payload still executes the action" do
    assert {:ok, counter} =
             snapshot_result(AikidoTest.AshFixtures.Domain.counter_start(%{id: "empty"}))

    assert {:ok, updated} =
             snapshot_result(AikidoTest.AshFixtures.Domain.counter_increment(counter, %{}))

    assert updated.count == 1

    assert {:ok, updated} =
             snapshot_result(AikidoTest.AshFixtures.Domain.counter_increment(updated, %{}))

    assert updated.count == 2
  end

  test "Ash policies authorize creation before a process starts" do
    assert {:error, %Ash.Error.Forbidden{}} =
             AikidoTest.AshFixtures.Domain.protected_start(%{id: "protected"})

    assert AikidoTest.Case.agent_pid(AikidoTest.AshFixtures.Instance, "protected") == nil

    assert {:ok, _} =
             AikidoTest.AshFixtures.Domain.protected_start(%{id: "protected"},
               actor: %{id: "user"}
             )

    assert is_pid(AikidoTest.Case.agent_pid(AikidoTest.AshFixtures.Instance, "protected"))
  end

  test "slice schedules retain their runtime declarations" do
    slice = AikidoTest.AshFixtures.CounterSlice

    assert [{"0 0 1 1 *", {AikidoTest.AshFixtures.CounterSlice, :tick}, options}] =
             Aikido.Slice.Info.schedules(slice)

    assert options[:data] == %{amount: 1}
  end

  test "scheduled-only Ash actions mutate their mounted slice" do
    resource = AikidoTest.AshFixtures.Composed
    agent = resource.initialize!()

    signal =
      Aikido.Signal.new!("aikido.ash.schedule.ash_counter_slice.tick", %{amount: 4},
        source: "/test"
      )

    assert {:ok, %{agent: updated}, []} =
             Aikido.AgentServer.apply_actions(
               signal,
               Map.merge(
                 Aikido.Signal.ctx(signal),
                 Map.merge(%{}, %{agent_module: resource, agent: agent, agent_id: agent.id})
               ),
               [{{AikidoTest.AshFixtures.CounterSlice, :tick}, %{amount: 4}}]
             )

    assert updated.state.counter.count == 4
    assert updated.state.state == %{}
    assert agent.state.counter.count == 0
  end

  test "native Ash slice actions preserve pure state transitions" do
    signal = Aikido.Signal.new!("slice.increment", %{amount: 3}, source: "/test")
    state = %{count: 2}

    assert {:ok, %Aikido.Types.ActionResult{changes: %{count: 5}, directives: []}} =
             then(signal, fn signal ->
               AikidoTest.AshFixtures.CounterSlice
               |> Ash.ActionInput.for_action(
                 :increment,
                 %{state: state, data: signal.data || %{}},
                 context: %{aikido: Map.put(%{}, :signal, signal)},
                 skip_unknown_inputs: [:*]
               )
               |> Ash.run_action()
             end)

    assert state == %{count: 2}
  end

  test "invalid team members return an error without delivering a signal" do
    assert {:ok, team} =
             snapshot_result(AikidoTest.AshFixtures.Domain.team_start(%{id: "invalid-member"}))

    assert {:error, _} =
             snapshot_result(
               AikidoTest.AshFixtures.Domain.team_send(team, %{
                 member: :unknown,
                 type: "counter.increment"
               })
             )

    assert {:ok, %{status: :stopped}} = AikidoTest.AshFixtures.Domain.team_stop(team)
  end

  test "colliding state paths are reported by the verifier" do
    output =
      ExUnit.CaptureIO.capture_io(:stderr, fn ->
        defmodule Elixir.AikidoTest.AshTest.DuplicatePaths do
          use Ash.Resource, domain: nil, extensions: [Aikido.Agent.Extension]

          agent do
            name "duplicate_paths"
            instance AikidoTest.AshFixtures.Instance
            slice :state, AikidoTest.AshFixtures.CounterSlice
          end
        end
      end)

    assert output =~ "Duplicate slice paths"
  end

  test "route declarations require a positional target" do
    output =
      ExUnit.CaptureIO.capture_io(:stderr, fn ->
        assert_raise CompileError, fn ->
          Code.compile_string("""
          defmodule AikidoTest.MissingSignalTarget do
            use Ash.Resource, extensions: [Aikido.Agent.Extension]

            agent do
              name "unrouted"
              route "missing.route"
            end
          end
          """)
        end
      end)

    assert output =~ "route/1"
  end

  test "mounted slices expose public actions once without duplicate agent routes" do
    resource = AikidoTest.AshFixtures.Composed

    signals =
      Enum.filter(
        Spark.Dsl.Extension.get_entities(resource, [:agent]),
        &match?(%Aikido.Agent.Route{public?: true}, &1)
      )

    assert Enum.sort(Enum.map(signals, &{&1.name, &1.action})) == [
             {:adopt_inherited, {resource, :inherit}},
             {:increment, {AikidoTest.AshFixtures.CounterSlice, :increment}}
           ]

    signal = Enum.find(signals, &(&1.name == :increment))
    assert signal.name == :increment
    assert signal.action == {AikidoTest.AshFixtures.CounterSlice, :increment}
    refute Ash.Resource.Info.action(resource, :internal)
    refute Ash.Resource.Info.action(resource, :tick)
    refute function_exported?(AikidoTest.AshFixtures.Domain, :composed_internal, 1)

    assert Aikido.Agent.Info.signal_routes(resource) == [
             {"aikido.agent.inherit", {resource, :inherit}, 20},
             {"aikido.agent.stop", {resource, :__aikido_stop_self__}, -20},
             {"aikido.agent.query.children", {resource, :__aikido_query_children__}, -20}
           ]

    assert Aikido.Agent.Info.slice_paths_for_action(resource)[
             signal.action
           ] == [:counter]

    reference = AikidoTest.AshFixtures.Domain.composed_start!(%{})

    assert {:ok, _} =
             AikidoTest.AshFixtures.Domain.composed_increment(reference.id, %{data: %{amount: 2}})

    assert %{counter: %{count: 2}} = AikidoTest.AshFixtures.Domain.composed_inspect!(reference.id)
  end

  test "duplicate domain names are reported by the verifier" do
    output =
      ExUnit.CaptureIO.capture_io(:stderr, fn ->
        defmodule Elixir.AikidoTest.AshTest.DuplicateDomain do
          use Ash.Domain, extensions: [Aikido.Domain.Extension], validate_config_inclusion?: false

          agents do
            agent :counter, AikidoTest.AshFixtures.Counter
            agent :counter, AikidoTest.AshFixtures.Composed
          end
        end
      end)

    assert output =~ "Got duplicate"
  end

  defp snapshot_result({:ok, %{resource: resource, id: id}}) do
    resource |> Ash.ActionInput.for_action(:inspect, %{agent: id}) |> Ash.run_action()
  end

  defp snapshot_result({:error, _} = error) do
    error
  end

  defp snapshot_result(%{resource: resource, id: id}) do
    resource |> Ash.ActionInput.for_action(:inspect, %{agent: id}) |> Ash.run_action!()
  end
end
