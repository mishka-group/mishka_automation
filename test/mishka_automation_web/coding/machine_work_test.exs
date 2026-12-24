# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.MachineWorkTest do
  @moduledoc """
  The tasks of a machine's page (#71): what its agent claimed shows on "On it now" and in "Tasks it
  took" while the page is open, by kind and paged, for its site and for a master on All sites.
  """

  # The page's host is the node's, and the hub counts its calls there.
  use MishkaAutomation.ConnCase, async: false
  use MishkaAutomation.Test.HubToolCase

  import MishkaAutomation.Dev.Generator, only: [generate: 1, coding_machine: 1, coding_task: 1]
  import MishkaAutomation.Test.Factory, only: [create_project!: 2]
  import MishkaAutomation.Test.Hub
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Coding.Machines
  alias MishkaAutomation.Coding.Machines.Work
  alias MishkaAutomation.{CodingMachine, CodingTask}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Test.Text

  setup :serve_localhost!

  setup %{site: site} do
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!([name: "Shop"], actor: admin, tenant: site.id)
    ctx = %{admin: admin, project: project, site: site}
    Map.merge(ctx, desk!(ctx))
  end

  # A machine and the agent that calls the hub from it.
  defp desk!(ctx) do
    key = hub_key!(group: "dev", actor: ctx.admin, tenant: ctx.site.id)

    machine =
      [name: "Desk", at_once: 8, project_ids: [ctx.project.id]]
      |> Keyword.merge(actor: ctx.admin, tenant: ctx.site.id)
      |> coding_machine()
      |> generate()

    called = %{site_id: ctx.site.id, client_id: key.id, user_id: ctx.admin.id}
    {:ok, machine} = Machines.pair_agent(called, machine.__metadata__.code)

    %{
      machine: machine,
      agent: caller(ctx.admin, ctx.site.id, client_id: key.id, group: "dev", read_only: false)
    }
  end

  defp task!(ctx, opts \\ []) do
    [project_id: ctx.project.id, actor: ctx.admin, tenant: ctx.site.id]
    |> Keyword.merge(opts)
    |> coding_task()
    |> generate()
  end

  defp claimed!(ctx, opts \\ []) do
    task = task!(ctx, opts)
    ctx.agent |> call_tool("tasks.claim", %{"task_id" => task.id}) |> assert_allowed()
    Ash.get!(CodingTask, task.id, tenant: ctx.site.id, authorize?: false)
  end

  # A step's task, as a run makes one: no person's action does.
  defp step!(task), do: Ash.Seed.update!(task, %{kind: :step, source: "Weekly notes"})

  defp stopped!(ctx, task) do
    {:ok, task} = CodingTask.change(task, :stop, %{why: "Done by hand"}, ctx.admin)
    task
  end

  defp open(ctx, tab, query \\ "", user \\ nil) do
    conn = log_in(build_conn_for_host(), user || ctx.admin)
    {:ok, view, _html} = live(conn, Routes.machine_path(ctx.machine.id, tab) <> query)
    _read = render_async(view)
    view
  end

  defp row?(view, testid, task),
    do: has_element?(view, "[data-testid=#{testid}][data-task='#{task.id}']")

  defp today(view),
    do: view |> element("[data-testid=machine-stat-tasks]") |> render() |> Text.unmarked()

  defp work(ctx, reader) do
    {:ok, machine} = CodingMachine.of(ctx.machine.id, reader)
    Work.read(machine, reader)
  end

  test "a task its agent claims shows on it at once, with how far it is", ctx do
    view = open(ctx, "overview")
    assert has_element?(view, "[data-testid=machine-now-none]", "It holds nothing right now")
    task = claimed!(ctx, title: "Guests see drafts", number: 12)
    _read = render_async(view)

    assert row?(view, "machine-now-task", task)
    row = view |> element("[data-testid=machine-now-task]") |> render()
    assert row =~ "Guests see drafts" and row =~ "shop · 12" and row =~ "Claimed"
    assert today(view) =~ "1 open"

    _stopped = stopped!(ctx, task)
    _read = render_async(view)
    assert has_element?(view, "[data-testid=machine-now-none]")
    assert today(view) =~ "1 stopped"
  end

  test "\"On it now\" shows four, and the numbers count them all", ctx do
    for _ <- 1..5, do: claimed!(ctx)
    waits = task!(ctx)
    work = work(ctx, ctx.admin)
    assert %{all: 5, factory: 5, step: 0, on_it: 5, today: %{all: 5, open: 5}} = work
    assert length(work.now) == Work.rows()
    refute waits.id in Enum.map(work.now, & &1.id)
  end

  test "the Tasks tab lists what it took, by kind, and a row opens the task", ctx do
    view = open(ctx, "tasks")
    assert has_element?(view, "[data-testid=machine-tasks-empty]", "It took no task yet")

    task = claimed!(ctx)
    step = ctx |> claimed!() |> step!()
    other = task!(ctx)

    view = open(ctx, "tasks")
    for taken <- [task, step], do: assert(row?(view, "machine-task", taken))
    refute row?(view, "machine-task", other)
    assert has_element?(view, "[data-testid=machine-tasks-kind-all]", "2")

    assert has_element?(
             view,
             "a[data-task='#{task.id}'][href='#{Routes.coding_job_path(task.id)}']"
           )

    view |> element("[data-testid=machine-tasks-kind-step]") |> render_click()
    _read = render_async(view)
    assert row?(view, "machine-task", step)
    refute row?(view, "machine-task", task)
    assert has_element?(view, "[data-testid=machine-task]", "Weekly notes")
  end

  test "a kind it never took says to choose all", ctx do
    _task = claimed!(ctx)
    view = open(ctx, "tasks", "&kind=step")
    assert has_element?(view, "[data-testid=machine-tasks-empty]", "Nothing of this kind")
  end

  test "the open tab follows a claim and a stop", ctx do
    _first = claimed!(ctx)
    view = open(ctx, "tasks")
    task = claimed!(ctx)
    _read = render_async(view)
    assert row?(view, "machine-task", task)
    _stopped = stopped!(ctx, task)
    _read = render_async(view)
    assert has_element?(view, "[data-task='#{task.id}'][data-state=stopped]", "Stopped")
  end

  test "a master on All sites reads the same, and another site reads none of it", ctx do
    task = claimed!(ctx)
    master = create_user_with_permissions!(["*"], [])
    AdminSite.keep(master, "all")
    assert ctx |> open("tasks", "", master) |> row?("machine-task", task)
    assert ctx |> open("overview", "", master) |> row?("machine-now-task", task)

    other = MishkaCmsCore.Test.Factory.create_site!()
    stranger = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)
    assert {:error, _not_theirs} = CodingMachine.of(ctx.machine.id, stranger)
    assert %{all: 0, now: []} = Work.read(ctx.machine, stranger)
  end

  test "its log tells a refusal apart, says who decides, and shows a new call on top", ctx do
    never = MishkaAutomation.Tools.of("tasks.list")
    {:ok, _saved} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, never, :never)
    ctx.agent |> call_tool("tasks.list", %{}) |> assert_denied()
    task = claimed!(ctx)

    view = open(ctx, "activity", "&log=refused")
    assert view |> lines() |> length() == 1
    view |> element("[data-testid=hub-call-row]") |> render_click()
    assert has_element?(view, "[data-testid=hub-call-refused-note]", "not the machine")

    all = open(ctx, "activity")
    assert [claim, _refused] = lines(all)
    assert claim =~ "tasks.claim"
    ctx.agent |> call_tool("tasks.context", %{"task_id" => task.id}) |> assert_allowed()
    _read = render_async(all)
    assert [newest | _older] = lines(all)
    assert newest =~ "tasks.context"
  end

  test "a log with nothing refused says so", ctx do
    _task = claimed!(ctx)
    view = open(ctx, "activity", "&log=refused")
    assert has_element?(view, "[data-testid=hub-call-empty]", "Nothing was refused or sent back.")
  end

  defp lines(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=hub-call-line]")
    |> Enum.map(&LazyHTML.text/1)
  end
end
