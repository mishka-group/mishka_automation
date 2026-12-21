Code.require_file("triage.exs", __DIR__)
ExUnit.start()

defmodule JidoSkill.TriageTest do
  use ExUnit.Case, async: true

  alias Jido.Agent.Directive.Reply
  alias Jido.AgentServer
  alias Jido.AgentServer.TurnResult
  alias JidoSkill.Triage.{Desk, Flow, Normalize, TicketSubmitted}

  @urgent %{subject: "Outage in search", priority: :urgent}

  test "Action and Signal validate their own boundaries" do
    assert {:ok, %{subject: "Outage in search"}} =
             Jido.Exec.run(Normalize, %{subject: "  Outage in search  "})

    assert {:error, %Jido.Error.ValidationError{}} =
             Jido.Exec.run(Normalize, %{subject: "  "})

    assert {:error, _reason} = TicketSubmitted.new(%{})
  end

  test "the Flow passes normalized data to the next Action" do
    assert {:ok, %{ticket: @urgent}} =
             Jido.Exec.run(Flow, %{subject: "  Outage in search  "})

    assert {:ok, %{ticket: %{subject: "Account question", priority: :normal}}} =
             Jido.Exec.run(Flow, %{subject: "Account question"})

    assert {:error, _reason} = Jido.Exec.run(Flow, %{subject: " "})
  end

  test "a Turn on a value returns candidate state and a reply directive" do
    desk = Desk.instantiate!(id: "triage-value")
    signal = TicketSubmitted.new!(%{subject: "  Outage in search  "})

    assert {:ok, next, [%Reply{signal: reply}]} = Jido.Agent.cmd(desk, signal)
    assert desk.state == %{subject: "", priority: :unassigned}
    assert next.state == @urgent
    assert %Jido.Signal{type: "ticket.triaged", data: @urgent} = reply
  end

  test "a live Turn commits and a failed Turn preserves the committed snapshot" do
    instance = JidoSkill.TriageTest.Instance
    start_supervised!({Jido, name: instance})
    assert {:ok, server} = Jido.start_agent(instance, Desk, id: "triage-live")
    assert :ok = AgentServer.await_ready(server)

    assert {:ok, %TurnResult{status: :committed, reply: reply}} =
             AgentServer.call(server, TicketSubmitted.new!(%{subject: "  Outage in search  "}))

    assert %Jido.Signal{type: "ticket.triaged", data: @urgent} = reply
    assert %{agent: %{state: @urgent}, agent_revision: revision} = AgentServer.snapshot(server)

    assert {:ok, %TurnResult{status: :failed}} =
             AgentServer.call(server, TicketSubmitted.new!(%{subject: "  "}))

    assert %{agent: %{state: @urgent}, agent_revision: ^revision} = AgentServer.snapshot(server)
  end
end
