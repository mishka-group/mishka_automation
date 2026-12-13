# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.ControlTest do
  @moduledoc """
  The memory-run controls (#142, ADR 0017): a site's and a workflow's saved state (on, paused,
  durable; the strictest holds), a workflow's cap, and Cancel what is in flight, each press kept
  as a `MishkaAutomation.MemoryAction` row and a line of the activity log; a site admin acts on
  their own site, a master names the site.
  """
  # The sites list is global, the runs in flight are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Memory

  alias MishkaAutomation.Activity.MemoryActions
  alias MishkaAutomation.{Memory, MemoryAction}
  alias MishkaAutomation.Memory.{Admission, Control, NodeCap, Nodes}
  alias MishkaAutomation.Settings.NodeCapForm
  alias MishkaCmsCore.Settings

  @gate [:mishka_cms, :automation_memory, :gate, :changed]
  @released [:mishka_cms, :automation_memory, :run, :released]

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.MemorySteps)
    %{site: site} = made = automation_site(%{})
    {:ok, _on} = Settings.put(Memory.sites_key(), [site.id])
    gate_heard()
    workflow = create_workflow!(%{project_id: made.project.id}, opts(made))

    plan =
      plan!([%{"id" => "t", "type" => "test.memory_tries"}], [],
        site_id: site.id,
        workflow_id: workflow.id
      )

    Map.merge(made, %{workflow: workflow, plan: plan})
  end

  defp rows(ctx) do
    MemoryAction
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    |> Enum.sort_by(& &1.at, DateTime)
    |> Enum.map(&{&1.scope, &1.kind, &1.from, &1.to, &1.count, &1.reason})
  end

  defp global_rows do
    MemoryAction
    |> Ash.read!(authorize?: false)
    |> Enum.filter(&(&1.scope == :global))
    |> Enum.sort_by(& &1.at, DateTime)
    |> Enum.map(&{&1.scope, &1.kind, &1.from, &1.to, &1.by_id})
  end

  defp lines(resource, opts) do
    opts
    |> Map.put(:resource, to_string(resource))
    |> MishkaCmsCore.Activity.Query.page()
    |> Enum.filter(&(&1.action in [:memory_node_cap, :memory_sites]))
  end

  defp held(plan) do
    {:ok, %{pid: pid}} = Memory.start(plan, %{"answer" => "hold", "pid" => self()})
    assert_receive {:tried, "t", 1, _key}
    pid
  end

  test "the strictest state holds: paused over durable over on" do
    assert Control.state(:on, nil) == :on
    assert Control.state(:on, :durable) == :durable
    assert Control.state(:durable, :paused) == :paused
    assert Control.state(:paused, :on) == :paused
  end

  test "a site's state reaches the next start, and each press is kept with why", ctx do
    ref = watch_telemetry([@gate])
    site_id = ctx.site.id

    assert {:ok, _paused} =
             MishkaAutomation.control_site_memory(:paused, %{reason: "The shop is down"},
               actor: ctx.admin,
               tenant: site_id
             )

    assert_receive {@gate, ^ref, _measurements, %{site_id: ^site_id, state: :paused}}
    assert {:error, :paused} = Memory.start(ctx.plan, %{})

    {:ok, _durable} =
      MishkaAutomation.control_site_memory(:durable, %{}, actor: ctx.admin, tenant: site_id)

    assert_receive {@gate, ^ref, _measurements, %{site_id: ^site_id, state: :durable}}
    assert {:error, :durable} = Memory.start(ctx.plan, %{})

    {:ok, _on} = MishkaAutomation.control_site_memory(:on, %{}, actor: ctx.admin, tenant: site_id)
    assert_receive {@gate, ^ref, _measurements, %{site_id: ^site_id, state: :on}}
    assert {:ok, _answer} = Memory.call(ctx.plan, %{})

    assert rows(ctx) == [
             {:site, :paused, "on", "paused", nil, "The shop is down"},
             {:site, :durable, "paused", "durable", nil, nil},
             {:site, :on, "durable", "on", nil, nil}
           ]
  end

  test "a site admin controls only their own site, a master names the site", ctx do
    other = create_site!()

    assert {:error, %Ash.Error.Forbidden{}} =
             MishkaAutomation.control_site_memory(:paused, %{},
               actor: ctx.admin,
               tenant: other.id
             )

    master = create_user_with_permissions!(["admin:dashboard:*"])

    assert {:ok, %{site_id: site_id}} =
             MishkaAutomation.control_site_memory(:paused, %{},
               actor: master,
               tenant: ctx.site.id
             )

    assert site_id == ctx.site.id
    assert Control.site_state(ctx.site.id) == :paused
    assert Control.site_state(other.id) == :on
  end

  test "a workflow's state and cap are kept with why and reach its next start", ctx do
    assert {:ok, paused} =
             MishkaAutomation.control_workflow_memory(
               ctx.workflow,
               %{memory_state: :paused, memory_at_once: 3, reason: "Too many orders"},
               opts(ctx)
             )

    assert {paused.memory_state, paused.memory_at_once} == {:paused, 3}
    assert {:error, :paused} = Memory.start(ctx.plan, %{}, memory_state: paused.memory_state)

    assert rows(ctx) == [
             {:workflow, :paused, "on", "paused", nil, "Too many orders"},
             {:workflow, :cap, nil, "3", nil, "Too many orders"}
           ]
  end

  test "Cancel what is in flight stops the workflow's runs and counts them", ctx do
    ref = watch_telemetry([@released])
    holding = [held(ctx.plan), held(ctx.plan)]
    other = held(plan!([%{"id" => "t", "type" => "test.memory_tries"}], [], site_id: ctx.site.id))

    assert {:ok, _workflow} =
             MishkaAutomation.control_workflow_memory(
               ctx.workflow,
               %{cancel: true, reason: "Stuck"},
               opts(ctx)
             )

    for pid <- holding,
        do: assert_receive({@released, ^ref, _in_flight, %{pid: ^pid, reason: :cancelled}})

    assert Admission.in_flight({:workflow, ctx.workflow.id}) == 0
    assert Memory.Stats.counts(ctx.workflow.id).cancelled == 2
    assert [{:workflow, :cancelled, nil, nil, 2, "Stuck"}] = rows(ctx)

    send(other, :go)
    assert_receive {@released, ^ref, _in_flight, %{pid: ^other, reason: :normal}}
  end

  test "a site's cancel stops all its runs", ctx do
    ref = watch_telemetry([@released])
    pid = held(ctx.plan)

    assert {:ok, %{count: 1}} =
             MishkaAutomation.control_site_memory(:cancelled, %{},
               actor: ctx.admin,
               tenant: ctx.site.id
             )

    assert_receive {@released, ^ref, _in_flight, %{pid: ^pid, reason: :cancelled}}
    assert Admission.in_flight(ctx.site.id) == 0
  end

  describe "each server's cap" do
    setup do
      on_exit(fn ->
        MishkaCmsCore.Settings.put(NodeCap.key(), nil)
        NodeCap.refresh()
      end)

      %{master: create_user_with_permissions!(["admin:dashboard:*"])}
    end

    defp cap!(actor, cap) do
      :ok = Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, "setting:updated")

      saved =
        NodeCapForm
        |> Ash.Changeset.for_create(:save, %{node_at_once: cap}, actor: actor)
        |> Ash.create()

      # The Keeper heard the same notice before this one reached the test; its state call waits
      # until it has put the cap.
      assert_receive %Phoenix.Socket.Broadcast{
        payload: %{data: %{key: "automation.memory.node_at_once"}}
      }

      _synced = :sys.get_state(MishkaAutomation.Memory.Keeper)
      saved
    end

    test "a master's cap holds every start of the server, and the Keeper puts it on the change",
         ctx do
      assert NodeCap.get() == NodeCap.ceiling()
      assert {:ok, %{node_at_once: 1, before: nil}} = cap!(ctx.master, 1)

      assert NodeCap.get() == 1
      assert MishkaAutomation.Settings.Defaults.memory(ctx.site.id).node == 1
      assert Nodes.level(MapSet.new()).cap == 1

      # The site's share of a server cap of 1 is 1 too, so the site's count refuses first.
      assert MishkaAutomation.Settings.Defaults.memory(ctx.site.id).at_once == 1
      pid = held(ctx.plan)

      assert {:error, :site_limit} =
               Memory.start(ctx.plan, %{"answer" => "hold", "pid" => self()})

      send(pid, :go)

      assert {:ok, %{node_at_once: nil, before: 1}} = cap!(ctx.master, nil)
      assert NodeCap.get() == NodeCap.ceiling()
    end

    test "a lower server cap lowers each site's share, and the Limits row's max follows", ctx do
      assert {:ok, _held} = cap!(ctx.master, 50)

      assert MishkaAutomation.Settings.Defaults.memory(ctx.site.id).at_once == 15

      row =
        Enum.find(
          MishkaAutomation.Settings.SiteLimits.rows(ctx.site.id),
          &(&1.name == "memory_at_once")
        )

      assert %{max: 15, default: 15} = row
    end

    test "each save of the cap is a line of the activity log, with who and the cap before and after, read by a master only",
         ctx do
      assert {:ok, _held} = cap!(ctx.master, 30)
      assert {:ok, _back} = cap!(ctx.master, nil)

      assert [
               {:global, :node_cap, nil, "30", by_id},
               {:global, :node_cap, "30", nil, by_id}
             ] = global_rows()

      assert by_id == ctx.master.id

      assert [back, held] = lines(MemoryAction, %{})
      assert held.action == :memory_node_cap and held.user_id == ctx.master.id

      assert unmarked(held.message) ==
               "Each server holds at most 30 memory runs at once (was the app's ceiling)."

      assert unmarked(back.message) ==
               "Each server holds at most the app's ceiling memory runs at once (was 30)."

      assert held.link == MishkaAutomationWeb.Routes.settings_path("memory")

      assert lines(MemoryAction, %{site_id: ctx.site.id}) == []
    end

    test "a cap above the ceiling is refused, and a site admin may not keep one", ctx do
      assert {:error, _over} =
               NodeCapForm
               |> Ash.Changeset.for_create(:save, %{node_at_once: NodeCap.ceiling() + 1},
                 actor: ctx.master
               )
               |> Ash.create()

      admin =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      assert {:error, %Ash.Error.Forbidden{}} =
               NodeCapForm
               |> Ash.Changeset.for_create(:save, %{node_at_once: 5}, actor: admin)
               |> Ash.create()

      assert MishkaCmsCore.Settings.get(NodeCap.key(), nil) == nil
      assert global_rows() == []
      assert NodeCap.held(0) == NodeCap.ceiling()
      assert NodeCap.held("12") == NodeCap.ceiling()
    end
  end

  describe "the sites that may run workflows in memory" do
    setup do
      on_exit(fn -> Settings.put(Memory.sites_key(), []) end)
      %{master: create_user_with_permissions!(["admin:dashboard:*"])}
    end

    defp sites!(actor, ids) do
      MishkaAutomation.Settings.SitesForm
      |> Ash.Changeset.for_create(:save, %{list: "memory", site_ids: ids}, actor: actor)
      |> Ash.create()
    end

    test "each save of the list is a line of the activity log, with who and the sites put on and taken off",
         ctx do
      other = create_site!(name: "Zeta shop", host: "zeta.localhost", active: true)

      assert {:ok, _saved} = sites!(ctx.master, [ctx.site.id, other.id])
      assert {:ok, _saved} = sites!(ctx.master, [other.id])

      assert Settings.get(Memory.sites_key(), []) == [other.id]

      assert [
               {:global, :sites, "1", "2", by_id},
               {:global, :sites, "2", "1", by_id}
             ] = global_rows()

      assert by_id == ctx.master.id

      assert [taken, put] = lines(MemoryAction, %{})
      assert put.action == :memory_sites and put.user_id == ctx.master.id

      assert unmarked(put.message) ==
               "2 sites may run workflows in memory (was 1). Put on: #{other.name}."

      assert unmarked(taken.message) ==
               "One site may run workflows in memory (was 2). Taken off: #{ctx.site.name}."

      assert lines(MemoryAction, %{site_id: ctx.site.id}) == []
    end

    test "a site admin may not save it, and nothing is kept", ctx do
      admin =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      assert {:error, %Ash.Error.Forbidden{}} =
               MishkaAutomation.control_memory_sites([], actor: admin)

      assert Settings.get(Memory.sites_key(), []) == [ctx.site.id]
      assert global_rows() == []
    end
  end

  describe "a server" do
    setup do
      on_exit(fn -> Admission.open() end)
      Nodes.heard(Nodes.level(MapSet.new()))
      %{master: create_user_with_permissions!(["admin:dashboard:*"])}
    end

    defp node_rows do
      MemoryAction
      |> Ash.read!(authorize?: false)
      |> Enum.filter(&(&1.scope == :node))
      |> Enum.sort_by(& &1.at, DateTime)
      |> Enum.map(&{&1.kind, &1.node, &1.count, &1.reason})
    end

    test "sends its numbers, and every server keeps the last of each", ctx do
      :ok = Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, Nodes.topic())
      pid = held(ctx.plan)
      here = node()

      :ok = Nodes.publish(MapSet.new([ctx.site.id]))
      assert_receive {:automation_memory_node, %{node: ^here, in_flight: 1, closed?: false}}
      _synced = :sys.get_state(MishkaAutomation.Memory.Keeper)

      assert %{node: ^here, schedulers: schedulers} = Nodes.get(here)
      assert schedulers == :erlang.system_info(:schedulers_online)
      assert [%{node: ^here}] = Nodes.list()
      send(pid, :go)
    end

    test "a master stops it taking memory runs, takes them again, and each press is kept",
         ctx do
      ref = watch_telemetry([@gate])
      name = to_string(node())

      assert {:ok, %{scope: :node}} =
               MishkaAutomation.control_node_memory(:closed, name, %{reason: "A deploy"},
                 actor: ctx.master
               )

      assert_receive {@gate, ^ref, _measurements, %{scope: :node, state: :closed}}
      assert Admission.closed?()
      assert {:error, :draining} = Memory.start(ctx.plan, %{})

      assert {:ok, _opened} =
               MishkaAutomation.control_node_memory(:opened, name, %{}, actor: ctx.master)

      assert_receive {@gate, ^ref, _measurements, %{scope: :node, state: :open}}
      refute Admission.closed?()

      assert [{:closed, ^name, nil, "A deploy"}, {:opened, ^name, nil, nil}] = node_rows()
    end

    test "a master cancels everything in flight on it, of every site", ctx do
      ref = watch_telemetry([@released])
      pid = held(ctx.plan)

      assert {:ok, %{count: 1}} =
               MishkaAutomation.control_node_memory(
                 :cancelled,
                 to_string(node()),
                 %{
                   reason: "Stuck"
                 },
                 actor: ctx.master
               )

      assert_receive {@released, ^ref, _in_flight, %{pid: ^pid, reason: :cancelled}}
      assert Admission.in_flight(:node) == 0
    end

    test "a site admin may not, and a server no longer heard is refused", ctx do
      name = to_string(node())

      assert {:error, %Ash.Error.Forbidden{}} =
               MishkaAutomation.control_node_memory(:closed, name, %{},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )

      assert {:error, %Ash.Error.Invalid{}} =
               MishkaAutomation.control_node_memory(:closed, "gone@nowhere", %{},
                 actor: ctx.master
               )

      refute Admission.closed?()
      assert node_rows() == []
    end
  end

  test "the activity log says what was pressed and why" do
    entry =
      MemoryActions.entry_from_row(%{
        "action" => "memory_cancelled",
        "event_id" => "1",
        "source_id" => nil,
        "payload" => %{"scope" => "site", "count" => 37, "reason" => "A bad deploy"}
      })

    assert entry.severity == :warn
    assert unmarked(entry.message) == "Stopped 37 memory runs on this site. Why: A bad deploy"

    paused =
      MemoryActions.entry_from_row(%{
        "action" => "memory_paused",
        "event_id" => "2",
        "source_id" => Ecto.UUID.generate(),
        "payload" => %{"scope" => "workflow", "workflow" => "Orders"}
      })

    closed =
      MemoryActions.entry_from_row(%{
        "action" => "memory_closed",
        "event_id" => "3",
        "source_id" => nil,
        "payload" => %{"scope" => "node", "node" => "a@host", "reason" => "A deploy"}
      })

    assert closed.severity == :warn
    assert unmarked(closed.message) == "Server a@host stopped taking memory runs. Why: A deploy"

    assert unmarked(paused.message) == "Paused memory runs of Orders."
    assert unmarked(paused.link) =~ "/automation/workflows/"

    limits =
      MemoryActions.entry_from_row(%{
        "action" => "memory_limits",
        "event_id" => "4",
        "source_id" => Ecto.UUID.generate(),
        "payload" => %{
          "scope" => "workflow",
          "workflow" => "Orders",
          "to" => "spill,20,5,input"
        }
      })

    assert limits.severity == :info
    assert unmarked(limits.badge_label) == "LIMITS"

    assert unmarked(limits.message) ==
             "Changed the memory limits of Orders: when full, a start runs durable; keeps its last 20 failures with their input; writes one run in 5. They hold from its next publish."
  end
end
