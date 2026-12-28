# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.MachineStepsTest do
  @moduledoc """
  "Steps here" on a machine's page (#71): the steps that name it, "Use the API model" and "Run it here again"
  with their Undo, what goes live at once and what waits in a draft, for a site admin and a master, and what
  a person without the workflow's rights sees and may not do.
  """

  # Step types are plugged in on a global event, and the page's host is the node's.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.StandInAgent
  import MishkaAutomation.Test.StandInRunner, only: [ready_machine!: 2]
  import MishkaCmsCore.Test.Admin
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.{CodingMachine, CodingTask, Workflow}
  alias MishkaAutomation.Test.UrlToDraft
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Test.Text

  setup :serve_localhost!
  setup :set_req_test_to_shared

  setup %{site: site} do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!([name: "Shop"], actor: admin, tenant: site.id)
    Map.merge(UrlToDraft.models!(site, admin), %{admin: admin, project: project})
  end

  setup ctx, do: agent!(ctx, name: "Desk", at_once: 5, owner_id: ctx.admin.id)

  defp step(id, name, settings),
    do: %{
      "id" => id,
      "type" => "ai.generate",
      "name" => name,
      "group" => "main",
      "settings" => Map.put(settings, "prompt", "Greet Ana.")
    }

  defp draft(steps, name),
    do: %{
      "meta" => %{"name" => name},
      "metadata" => %{"sandbox_first" => false},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => steps
    }

  defp live!(ctx, steps, name \\ "Cities"),
    do:
      published_workflow!(
        %{project_id: ctx.project.id, name: name, draft: draft(steps, name)},
        opts(ctx)
      )

  defp mine(ctx, more \\ %{}),
    do:
      step("ask", "Say hello", Map.merge(%{"work" => "mine", "machine" => ctx.machine.id}, more))

  defp open(user, machine) do
    {:ok, view, _html} =
      live(log_in(build_conn_for_host(), user), Routes.machine_path(machine.id, "steps"))

    _read = render_async(view)
    view
  end

  defp press(view, testid), do: view |> element("[data-testid=#{testid}]") |> render_click()
  defp answer(view), do: view |> form("[data-role=gervaz-question] form") |> render_submit()

  defp said(view),
    do: view |> render() |> LazyHTML.from_fragment() |> LazyHTML.text() |> Text.unmarked()

  defp settings(workflow, of \\ :draft) do
    saved =
      Ash.get!(Workflow, workflow.id,
        action: :read_any,
        load: [:live_version],
        authorize?: false
      )

    definition = if of == :draft, do: saved.draft, else: saved.live_version.definition
    definition["steps"] |> Enum.find(&(&1["id"] == "ask")) |> Map.fetch!("settings")
  end

  defp master!, do: create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: nil)

  test "moves a step to the API model and back, live at once, for a site admin and a master",
       ctx do
    for user <- [ctx.admin, master!()] do
      workflow = live!(ctx, [mine(ctx, %{"hours" => 2})], "Of #{user.id}")
      view = open(user, ctx.machine)
      row = "[data-testid=machine-step][data-state=here]"
      assert has_element?(view, row, "Say hello")

      assert view
             |> element("#{row} [data-testid=machine-step-off]")
             |> render()
             |> Text.unmarked() =~
               "Waits 2 h, then the API model"

      assert view |> element("[data-testid=machine-stat-steps]") |> render() |> Text.unmarked() =~
               "in 1 workflow"

      press(view, "machine-step-model")
      assert said(view) =~ "Run \"Say hello\" on the API model?"
      answer(view)
      assert said(view) =~ "\"Say hello\" uses the API model from the next run."
      assert %{"work" => "api"} = settings(workflow, :live)

      assert has_element?(
               view,
               "[data-testid=machine-step][data-state=moved]",
               "Moved to the API model"
             )

      press(view, "machine-step-here")
      assert said(view) =~ "\"Say hello\" runs on \"Desk\" again."
      assert %{"work" => "mine", "machine" => id} = settings(workflow, :live)
      assert id == ctx.machine.id

      # Its Undo gives it to the model again.
      send(view.pid, {:toast_undo, "machine_step_undo"})
      _heard = render_async(view)
      assert %{"work" => "api"} = settings(workflow, :live)

      Ash.Seed.update!(workflow, %{state: :archived, archived_at: DateTime.utc_now()})
    end
  end

  test "running it here again gives the next run a task of its own, and no finished run a second",
       ctx do
    workflow = live!(ctx, [mine(ctx)])

    run = fn ->
      run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
      drain()
      task = take!(ctx.agent)
      hand_in!(ctx.agent, task.task_id, %{"answer" => "Hi"})
      drain()
      run.id
    end

    first = run.()
    view = open(ctx.admin, ctx.machine)
    press(view, "machine-step-model")
    answer(view)
    press(view, "machine-step-here")

    assert %{ready: []} = call!(ctx.agent, "tasks.list")
    second = run.()

    tasks = Ash.read!(CodingTask, tenant: ctx.site.id, authorize?: false)
    assert Enum.sort(Enum.map(tasks, & &1.run_id)) == Enum.sort([first, second])
    assert Enum.all?(tasks, &(&1.state == :done))
  end

  test "an unpaired machine's step says what does it now, and offers only what changes it", ctx do
    live!(ctx, [mine(ctx, %{"hours" => 2})], "Moves")
    live!(ctx, [mine(ctx, %{"hours" => 2, "if_off" => "stop"})], "Stops")

    {:ok, machine} = CodingMachine.change(ctx.machine, :unpair, %{why: "Sold"}, ctx.admin)
    view = open(ctx.admin, machine)

    row = fn name ->
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=machine-step]")
      |> Enum.find(&(LazyHTML.text(&1) =~ name))
    end

    assert LazyHTML.text(row.("Moves")) =~ "Uses the API model"
    assert LazyHTML.text(row.("Stops")) =~ "The step fails"
    refute LazyHTML.text(row.("Moves")) =~ "Waits"

    offers? = &(row.(&1) |> LazyHTML.query("[data-testid=machine-step-model]") |> Enum.any?())
    refute offers?.("Moves")
    assert offers?.("Stops")
  end

  test "a draft with other changes keeps the change for its publish, and says so", ctx do
    workflow = live!(ctx, [mine(ctx)])

    {:ok, _changed} =
      workflow
      |> Ash.Changeset.for_update(
        :save_draft,
        %{draft: put_in(workflow.draft, ["steps", Access.at(0), "name"], "Say hi")},
        opts(ctx)
      )
      |> Ash.update()

    view = open(ctx.admin, ctx.machine)
    press(view, "machine-step-model")
    answer(view)

    assert said(view) =~
             "\"Cities\" is changed in its draft, not in what runs. Its draft holds other changes that are not live yet."

    assert %{"work" => "api"} = settings(workflow)
    assert %{"work" => "mine"} = settings(workflow, :live)
  end

  test "a machine that takes no work of the project any more gives its step away, and not back",
       ctx do
    workflow = live!(ctx, [mine(ctx)])
    Ash.Seed.update!(ctx.machine, %{project_ids: []})
    view = open(ctx.admin, ctx.machine)
    press(view, "machine-step-model")
    answer(view)
    assert %{"work" => "api"} = settings(workflow, :live)

    press(view, "machine-step-here")
    assert said(view) =~ "Desk: This project may not send work to this machine."
    assert %{"work" => "api"} = settings(workflow)
  end

  test "the server runner lists the steps of a Server agent, and moves one and back", ctx do
    server = ready_machine!(ctx, kind: :server, name: "Rack")
    workflow = live!(ctx, [step("ask", "Say hello", %{"work" => "server"})])
    view = open(ctx.admin, server)

    assert has_element?(
             view,
             "[data-testid=machine-step][data-state=here]",
             "Runs on the API keys"
           )

    press(view, "machine-step-model")
    answer(view)
    assert said(view) =~ "uses the API model from the next run"
    assert %{"work" => "api"} = settings(workflow, :live)
    press(view, "machine-step-here")
    assert %{"work" => "server"} = settings = settings(workflow, :live)
    refute settings["machine"]
  end

  test "a Coding agent step has no API model to move to; an empty list says where to begin",
       ctx do
    view = open(ctx.admin, ctx.machine)
    assert has_element?(view, "[data-testid=machine-steps-none]", "No step runs here yet")

    code = %{
      "id" => "ask",
      "type" => "agent.session",
      "name" => "Fix it",
      "group" => "main",
      "settings" => %{"task" => "Fix it", "machine" => ctx.machine.id}
    }

    live!(ctx, [code])
    view = open(ctx.admin, ctx.machine)
    assert has_element?(view, "[data-testid=machine-step]", "Fix it")
    refute has_element?(view, "[data-testid=machine-step-model]")
  end

  test "lists a step that runs here because its group does, and gives it back to its group",
       ctx do
    draft =
      put_in(
        draft([step("ask", "Say hello", %{})], "Cities"),
        ["groups", Access.at(0), "runs_on"],
        ctx.machine.id
      )

    workflow =
      published_workflow!(%{project_id: ctx.project.id, name: "Cities", draft: draft}, opts(ctx))

    view = open(ctx.admin, ctx.machine)
    assert said(view) =~ "Say hello"
    press(view, "machine-step-model")
    answer(view)
    assert %{"work" => "api"} = settings(workflow)
    assert %{"work" => "api"} = settings(workflow, :live)

    press(view, "machine-step-here")
    refute settings(workflow)["work"]
    assert %{"work" => "mine", "machine" => id} = settings(workflow, :live)
    assert id == ctx.machine.id
  end

  test "shows no workflow a person may not read, and none of another site", ctx do
    live!(ctx, [mine(ctx)], "Secret plans")

    reader =
      create_user_with_permissions!(["admin:dashboard:automation:agents:read"],
        site_id: ctx.site.id
      )

    view = open(reader, ctx.machine)
    refute said(view) =~ "Secret plans"
    refute has_element?(view, "[data-testid=machine-step]")
  end
end
