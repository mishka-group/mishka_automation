Code.require_file("counter.exs", __DIR__)
ExUnit.start()

defmodule JidoSkill.CounterTest do
  use ExUnit.Case, async: true

  alias Jido.AgentServer
  alias JidoSkill.Counter

  test "the DSL, map, and JSON produce the same definition" do
    definition = Counter.from_dsl()
    assert definition == Counter.from_map()
    assert {:ok, ^definition} = Counter.from_json()
  end

  test "all three definitions run the same turn on an agent value" do
    for {format, definition} <- definitions() do
      agent = Jido.Agent.instantiate!(definition, id: Atom.to_string(format))
      assert {:ok, updated, []} = Jido.Agent.cmd(agent, Counter.add_signal(3))
      assert agent.state == %{count: 0}
      assert updated.state == %{count: 3}
    end
  end

  test "all three definitions commit the same live turn" do
    instance = JidoSkill.CounterTest.Instance
    supervisor = start_supervised!(Supervisor.child_spec({Jido, name: instance}, id: instance))
    monitor = Process.monitor(supervisor)

    for {format, definition} <- definitions() do
      agent = Jido.Agent.instantiate!(definition, id: Atom.to_string(format))
      assert {:ok, server} = Jido.start_agent(instance, agent)
      assert :ok = AgentServer.await_ready(server)

      assert {:ok, %AgentServer.TurnResult{status: :committed}} =
               AgentServer.call(server, Counter.add_signal(3))

      assert AgentServer.snapshot(server).agent.state == %{count: 3}
    end

    assert :ok = stop_supervised(instance)
    assert_receive {:DOWN, ^monitor, :process, ^supervisor, _reason}, 1_000
  end

  test "invalid state and command input are rejected" do
    definition = Counter.from_map()

    assert {:error, _} =
             Jido.Agent.instantiate(definition, id: "invalid", state: %{count: "zero"})

    agent = Jido.Agent.instantiate!(definition, id: "invalid-input")

    assert {:error, _} = Jido.Agent.cmd(agent, Counter.add_signal("three"))
    assert agent.state == %{count: 0}
  end

  test "JSON cannot resolve an action absent from the catalog" do
    catalog =
      Jido.Catalog.from_targets!(__MODULE__, :jido, %{
        {"agents/counter", 1} => Counter.DSL,
        {"schemas/counter", 1} => Counter.from_dsl().schema
      })

    json = File.read!(Path.join(__DIR__, "counter.json"))

    assert {:error,
            [%Jido.Codec.Issue{code: :reference, details: %{identifier: "actions/counter-add"}}]} =
             Jido.Codec.decode_json(json, Counter.codec_options(catalog))
  end

  defp definitions do
    {:ok, json} = Counter.from_json()
    [dsl: Counter.from_dsl(), map: Counter.from_map(), json: json]
  end
end
