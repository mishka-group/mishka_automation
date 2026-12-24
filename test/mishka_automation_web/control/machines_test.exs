# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Control.MachinesTest do
  @moduledoc """
  The coding agents and the evals on the Control room's map (#79): each machine with what its
  tasks do now, read in one query, as its site's admin, a master on All sites and a person without
  the right see it; the share of the eval cases that pass; and both change while the page is open.
  """
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Dev.Generator,
    only: [generate: 1, coding_machine: 1, coding_task: 1]

  import MishkaAutomation.Test.Evals
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.{Coding, CodingTask}
  alias MishkaAutomation.Settings.Installed
  alias MishkaAutomation.Test.ProbeEvals
  alias MishkaAutomationWeb.Control.{Machines, Page}
  alias MishkaAutomationWeb.Control.Map, as: ControlMap
  alias MishkaAutomationWeb.Routes

  @path "/admin/dashboard/automation/control"

  setup :serve_localhost!
  setup :automation_site

  defp machine!(ctx, name, opts \\ []) do
    machine =
      [name: name, project_ids: [ctx.project.id], actor: ctx.admin, tenant: ctx.site.id]
      |> coding_machine()
      |> generate()

    seen = Keyword.get(opts, :seen, DateTime.utc_now())
    Ash.Seed.update!(machine, %{paired_at: DateTime.utc_now(), last_seen_at: seen})
  end

  defp task!(ctx, machine, state, fields \\ %{}) do
    task =
      [project_id: ctx.project.id, actor: ctx.admin, tenant: ctx.site.id]
      |> coding_task()
      |> generate()

    Ash.Seed.update!(
      task,
      Map.merge(%{machine_id: machine.id, state: state}, fields)
    )
  end

  defp boxes(user), do: user |> Page.read() |> ControlMap.graph() |> boxes_of()
  defp boxes_of(graph), do: Map.new(graph.nodes, &{&1.id, &1})

  defp rows(box), do: Map.new(box.rows, fn {label, value} -> {unmarked(label), value} end)

  defp open(user) do
    {:ok, view, _html} = live(log_in(build_conn_for_host(), user), @path)
    render_async(view)
    view
  end

  defp on_map(id), do: ~s([data-testid=control-node][data-id="#{id}"])

  test "a machine counts its tasks at work, those that wait and those that failed today", ctx do
    now = DateTime.utc_now()
    laptop = machine!(ctx, "Office laptop")
    server = machine!(ctx, "Runner")
    machine!(ctx, "Old one", seen: DateTime.add(now, -2, :hour))

    task!(ctx, server, :writing, %{cost: Decimal.new("0.50"), last_call_at: now})
    task!(ctx, server, :planning)
    task!(ctx, laptop, :waiting, %{cost: Decimal.new("1.25"), last_call_at: now})
    task!(ctx, laptop, :failed, %{ended_at: now})
    task!(ctx, laptop, :failed, %{ended_at: DateTime.add(now, -3, :day)})
    task!(ctx, laptop, :done, %{ended_at: now})

    {[first, second, third], asked} = queries(fn -> Machines.read(ctx.admin, now) end)
    assert [_one] = asked

    assert Enum.map([first, second, third], &to_string(&1.name)) == [
             "Runner",
             "Office laptop",
             "Old one"
           ]

    boxes = boxes(ctx.admin)
    assert %{state: :run, live: true, n: "2"} = boxes["mach:" <> server.id]

    assert %{state: :wait, n: "1", href: href} = asks = boxes["mach:" <> laptop.id]
    assert href == Routes.machine_path(laptop.id)

    assert %{
             "Tasks at work" => "0",
             "Waiting for a person" => "1",
             "Failed today" => "1",
             "Spent today, estimated" => "$1.25"
           } = rows(asks)

    assert unmarked(boxes["more:machines"].name) == "+1 more"
    links = ControlMap.graph(Page.read(ctx.admin)).links
    assert %{a: "mach:" <> laptop.id, b: "decisions", tone: :wait} in links
  end

  test "a workflow whose step a machine does has a line to it", ctx do
    machine = machine!(ctx, "Runner")

    draft = %{
      "meta" => %{"name" => "Fixes"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "wait",
          "group" => "main",
          "type" => "flow.log",
          "name" => "Wait",
          "settings" => %{"message" => "Done"}
        }
      ]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    for _ <- 1..2, do: task!(ctx, machine, :writing, %{run_id: run.id})

    assert [%{a: from, b: to, tone: :run}] = ctx.admin |> Machines.read() |> Machines.links()
    assert {from, to} == {"wf:" <> workflow.id, "mach:" <> machine.id}
  end

  test "a site with no machine, a person without the right and a site that has them off", ctx do
    assert %{n: "0", href: href} = boxes(ctx.admin)["mach"]
    assert href == Routes.agents_path()

    reader =
      create_user_with_permissions!(["admin:dashboard:automation:project"], site_id: ctx.site.id)

    machine!(ctx, "Runner")
    assert Machines.read(reader) == nil
    assert %{n: "—", rows: []} = boxes(reader)["mach"]

    {:ok, _off} = Installed.set(ctx.admin, ctx.site.id, Coding.plugin(), false)
    assert Machines.read(ctx.admin) == :off
    refute Enum.any?(boxes(ctx.admin), fn {id, _box} -> String.starts_with?(id, "mach") end)
  end

  test "one site's admin sees their machines, a master on All sites every site's", ctx do
    other = automation_site(%{})
    mine = machine!(ctx, "Runner")
    theirs = machine!(other, "Runner")
    task!(other, theirs, :writing)

    assert ctx.admin |> Machines.read() |> Enum.map(& &1.id) == [mine.id]

    master = create_admin("every-machine@example.com")
    assert [first, second] = Machines.read(master)
    assert {first.id, first.aggregates.working} == {theirs.id, 1}
    assert {second.id, second.aggregates.working} == {mine.id, 0}
  end

  test "Teams and Checks say that they are not built, with no number", ctx do
    view = open(ctx.admin)

    for id <- ~w(teams checks) do
      assert has_element?(view, on_map(id) <> "[data-role=later]", words("Not built yet"))
    end

    refute has_element?(view, "[data-role=sample]")
  end

  test "a task stopped elsewhere changes its machine's box, and a line it writes reads nothing",
       ctx do
    machine = machine!(ctx, "Runner")
    task = task!(ctx, machine, :writing)
    box = on_map("mach:" <> machine.id)
    view = open(ctx.admin)
    assert has_element?(view, box <> "[data-state=run]")

    {:ok, _stopped} = CodingTask.change(task, :stop, %{why: "Not needed"}, ctx.admin)
    render(view)
    render_async(view)
    assert has_element?(view, box <> "[data-state=ok]")

    [topic] = MishkaAutomation.Topics.coding(ctx.site.id)
    endpoint = Application.fetch_env!(:mishka_cms_core, :endpoint)

    {_page, asked} =
      queries(fn ->
        endpoint.broadcast(topic, "line", %{})
        render(view)
      end)

    assert asked == []
  end

  describe "the evals" do
    setup do
      :ok = plug_in(:eval_subjects, ProbeEvals.Subjects)
      :ok = plug_in(:checks, ProbeEvals.Checks)
      on_exit(&ProbeEvals.reset/0)
    end

    test "say the share of the cases that pass, rounded down, and never green for none", ctx do
      assert %{n: "—", state: :idle} = boxes(ctx.admin)["evals"]

      suite = suite!(ctx.site, "probe.search")

      for {good, n} <- Enum.with_index([true, true, false]),
          do: example!(suite, "example #{n}", input: %{"good" => good}, expect: ["probe.says"])

      run!(suite)

      assert %{n: "66%", state: :warn, href: href} = box = boxes(ctx.admin)["evals"]
      assert href == Routes.evals_path()

      assert %{"Suites checked" => "1", "Cases checked" => "3", "Passing" => "2"} = rows(box)
    end
  end
end
