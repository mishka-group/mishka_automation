# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.RunParts do
  @moduledoc false
  use Phoenix.Component

  def call(%{page: "automation.run", kind: :tab, parts: parts} = data) do
    tab = %{key: "test_extension.trace", label: "Trace", order: 50, render: {__MODULE__, :tab}}
    {:reply, %{data | parts: parts ++ [tab]}}
  end

  def call(%{page: "automation.run", kind: :fact, parts: parts} = data) do
    fact = %{key: "test_extension.cost", label: "Cost", render: {__MODULE__, :fact}}
    {:reply, %{data | parts: parts ++ [fact]}}
  end

  def call(data), do: {:reply, data}

  def tab(assigns), do: ~H(<p data-testid="trace-tab">{@record.step.name}</p>)
  def fact(assigns), do: ~H(<p data-testid="cost-fact">{@record.number}</p>)
end

defmodule MishkaAutomationWeb.RunPageTest do
  @moduledoc """
  One run's page (#57): the lane with each step's state, the record pinned in the address with its
  tab kept, the panel of each run state, Stop with its question, Run again from the failed step,
  the log and the journal growing live, and another extension's tab and fact.
  """

  # serve_localhost!/1 caches the master site for the node; the step types and the parts plugin
  # rebuild global events.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import MishkaAutomation.Test.Engine, only: [drain: 0]

  alias MishkaAutomation.Test.Work
  alias MishkaCmsCore.Test.Installer
  alias MishkaCmsCoreWeb.Live.Admin.PageParts

  @root "/admin/dashboard/automation/runs/"

  setup :serve_localhost!

  setup %{site: site} do
    :ok =
      Installer.register!(
        MishkaAutomation.Test.Plugins.WorkSteps,
        MishkaAutomation.Plugins.event(:step_types)
      )

    Work.reset()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Pages"}, actor: admin, tenant: site.id)
    %{admin: admin, project: project, opts: [actor: admin, tenant: site.id]}
  end

  defp workflow!(ctx, ids) do
    steps =
      Enum.map(
        ids,
        &%{
          "id" => &1,
          "type" => "test.work",
          "name" => "Step " <> &1,
          "retry" => %{"max_attempts" => 1}
        }
      )

    pipes =
      steps
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.map(fn [from, to] -> %{"from" => from["id"], "to" => to["id"]} end)

    draft = %{
      "meta" => %{"name" => "Three steps"},
      "trigger" => %{"type" => "manual"},
      "groups" => Enum.map(steps, &%{"key" => &1["id"], "name" => &1["id"]}),
      "steps" => Enum.map(steps, &Map.put(&1, "group", &1["id"])),
      "pipes" => pipes
    }

    %{project_id: ctx.project.id, draft: draft}
    |> MishkaAutomation.create_workflow!(ctx.opts)
    |> MishkaAutomation.publish_workflow!(ctx.opts)
  end

  defp run!(ctx, input \\ %{}) do
    workflow = workflow!(ctx, ["a", "b", "c"])
    run = MishkaAutomation.start_run!(%{workflow_id: workflow.id, input: input}, ctx.opts)
    drain()
    MishkaAutomation.get_run!(run.id, ctx.opts)
  end

  test "a finished run draws each step done, its panel, its facts and its journal", ctx do
    run = run!(ctx)
    {:ok, view, _html} = live(ctx.conn, @root <> run.id)

    for id <- ["a", "b", "c"] do
      assert has_element?(view, ~s([data-testid=run-lane-step-#{id}][data-state=done]))
    end

    assert has_element?(view, "[data-testid=run-panel][data-panel=finished]")
    assert has_element?(view, "[data-testid=run-made]", "The last step handed on its result")
    assert has_element?(view, "[data-testid=run-fact-workflow]", "Three steps")
    assert has_element?(view, "[data-testid=run-again]")
    refute has_element?(view, "[data-testid=run-stop]")
    assert render_async(view) =~ "Run finished well"
    assert has_element?(view, "[data-testid=run-step-row]")
  end

  test "Config draws the step type's own form as it ran, every field disabled", ctx do
    draft = %{
      "meta" => %{"name" => "Wait a minute"},
      "trigger" => %{"type" => "manual"},
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "pause",
          "group" => "main",
          "type" => "delay",
          "name" => "Pause",
          "settings" => %{"seconds" => 60}
        }
      ]
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> MishkaAutomation.create_workflow!(ctx.opts)
      |> MishkaAutomation.publish_workflow!(ctx.opts)

    run = MishkaAutomation.start_run!(%{workflow_id: workflow.id}, ctx.opts)
    drain()

    {:ok, view, _html} = live(ctx.conn, @root <> run.id <> "?step=pause&tab=config")

    assert has_element?(view, "[data-testid=run-config] fieldset[disabled]")

    assert has_element?(
             view,
             ~s([data-testid=run-config] fieldset[disabled] input[name$="[seconds]"][value="60"])
           )

    refute has_element?(view, "[data-testid=run-config] dl dt", "seconds")
  end

  test "a step is pinned by its node and by its row, the tab stays, and Follow unpins", ctx do
    run = run!(ctx)
    {:ok, view, _html} = live(ctx.conn, @root <> run.id <> "?tab=io")

    assert has_element?(view, "[data-testid=run-io]")
    view |> element("[data-testid=run-lane-pick-a]") |> render_click()
    assert_patch(view, @root <> run.id <> "?step=a&tab=io")
    assert has_element?(view, "[data-testid=run-record-head]", "Step a")

    assert has_element?(
             view,
             ~s([data-testid=run-record-type][href="/admin/dashboard/automation/library/steps/test.work"])
           )

    assert has_element?(view, "[data-testid=run-io-input]")

    view |> element("[data-testid=run-follow-step]") |> render_click()
    assert_patch(view, @root <> run.id <> "?tab=io")

    {:ok, view, _html} = live(ctx.conn, @root <> run.id <> "?tab=nope&step=b")
    assert has_element?(view, "[data-testid=run-log]")
    assert has_element?(view, "[data-testid=run-log-line]")
  end

  test "a failed run shows its error and starts again from the failed step", ctx do
    run = run!(ctx, %{"fail_once" => ["b"]})
    {:ok, view, _html} = live(ctx.conn, @root <> run.id)

    assert has_element?(view, "[data-testid=run-panel][data-panel=failed]", "Failed at")
    assert has_element?(view, "[data-testid=run-lane-step-b][data-state=fail]")

    view |> element("[data-testid=run-restart]") |> render_click()
    assert render(view) =~ "Run again from"
    render_submit(view, "question_confirm", %{})

    {path, _flash} = assert_redirect(view)
    assert path =~ @root
    drain()

    {:ok, again, _html} = live(ctx.conn, path)
    assert has_element?(again, "[data-testid=run-lane-step-a][data-state=kept]")
    assert has_element?(again, "[data-testid=run-lane-step-b][data-state=done]")
    assert has_element?(again, "[data-testid=run-fact-restarted_from]")
  end

  test "Stop asks first, then the run is stopped by the person", ctx do
    workflow = workflow!(ctx, ["a", "b"])
    run = MishkaAutomation.start_run!(%{workflow_id: workflow.id}, ctx.opts)
    {:ok, view, _html} = live(ctx.conn, @root <> run.id)

    view |> element("[data-testid=run-stop]") |> render_click()
    assert render(view) =~ "Stop run #"
    render_submit(view, "question_confirm", %{})

    assert MishkaAutomation.get_run!(run.id, ctx.opts).state == :cancelled
    assert has_element?(view, "[data-testid=run-panel][data-panel=stopped]")
  end

  test "lines appear without a reload as the run moves", ctx do
    workflow = workflow!(ctx, ["a"])
    run = MishkaAutomation.start_run!(%{workflow_id: workflow.id}, ctx.opts)
    {:ok, view, _html} = live(ctx.conn, @root <> run.id)
    render_async(view)
    refute render(view) =~ "Run finished well"

    Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, MishkaAutomation.Topics.run_events(run.id))
    drain()
    assert_receive %Phoenix.Socket.Broadcast{payload: %{data: %{kind: "run_finished"}}}

    assert render(view) =~ "Run finished well"
    assert has_element?(view, "[data-testid=run-panel][data-panel=finished]")
  end

  test "the builder's step log opens the run on that step's log", ctx do
    run = run!(ctx)

    html =
      render_component(MishkaAutomationWeb.Builder.StepLogs,
        id: "logs",
        step: %{id: "b"},
        session: %{resource_id: run.workflow_id},
        current_user: ctx.admin
      )

    assert html =~ ~s(href="#{@root}#{run.id}?step=b&amp;tab=log")
  end

  test "a viewer of the project reads the run, with no Stop, Run again or builder link", ctx do
    workflow = workflow!(ctx, ["a", "b"])
    run = MishkaAutomation.start_run!(%{workflow_id: workflow.id}, ctx.opts)

    viewer =
      create_admin("viewer#{System.unique_integer([:positive])}@example.com", ctx.site.id, [
        "admin:dashboard:automation:workflow"
      ])

    MishkaAutomation.add_member!(
      %{project_id: ctx.project.id, user_id: viewer.id, role: :viewer},
      ctx.opts
    )

    {:ok, view, _html} = live(log_in(build_conn_for_host(), viewer), @root <> run.id)

    assert has_element?(view, "[data-testid=run-lane]")
    refute has_element?(view, "[data-testid=run-stop]")
    refute has_element?(view, "[data-testid=run-again]")
    refute has_element?(view, "[data-testid=run-change-step]")
  end

  describe "a run that waits for a person" do
    setup ctx do
      draft = %{
        "meta" => %{"name" => "Ask first"},
        "trigger" => %{"type" => "manual"},
        "groups" => [%{"key" => "main", "name" => "Main"}],
        "steps" => [
          %{
            "id" => "ask",
            "group" => "main",
            "type" => "approval",
            "name" => "Approve it",
            "settings" => %{"prompt" => "Go on?", "answered_by" => ["role:publisher"]}
          },
          %{
            "id" => "after",
            "group" => "main",
            "type" => "test.work",
            "name" => "After",
            "retry" => %{"max_attempts" => 1}
          }
        ]
      }

      workflow =
        %{project_id: ctx.project.id, draft: draft}
        |> MishkaAutomation.create_workflow!(ctx.opts)
        |> MishkaAutomation.publish_workflow!(ctx.opts)

      run = MishkaAutomation.start_run!(%{workflow_id: workflow.id}, ctx.opts)
      drain()
      %{run: MishkaAutomation.get_run!(run.id, ctx.opts)}
    end

    test "Approve moves the run on, also in a second window", ctx do
      assert ctx.run.state == :waiting
      {:ok, view, _html} = live(ctx.conn, @root <> ctx.run.id)
      {:ok, other, _html} = live(ctx.conn, @root <> ctx.run.id)

      assert has_element?(
               view,
               "[data-testid=run-panel][data-panel=waiting] [data-testid=run-card]"
             )

      view |> element("[data-testid=run-approve]") |> render_click()
      drain()

      assert MishkaAutomation.get_run!(ctx.run.id, ctx.opts).state == :succeeded
      render(other)
      assert has_element?(other, "[data-testid=run-panel][data-panel=finished]")
    end

    test "the card's time left turns amber in the browser under an hour", ctx do
      {:ok, view, _html} = live(ctx.conn, @root <> ctx.run.id)

      assert has_element?(view, ~s([data-testid=run-card] time[data-warn="3600"]))
      refute has_element?(view, "[data-testid=run-card] time[data-warning]")
    end

    test "Reject needs a reason, then stops the run", ctx do
      {:ok, view, _html} = live(ctx.conn, @root <> ctx.run.id)

      view |> element("[data-testid=run-reject]") |> render_click()
      html = render_submit(view, "question_confirm", %{"reason" => ""})
      assert html =~ "Please say why"
      assert MishkaAutomation.get_run!(ctx.run.id, ctx.opts).state == :waiting

      render_submit(view, "question_confirm", %{"reason" => "Not now"})
      drain()
      refute MishkaAutomation.get_run!(ctx.run.id, ctx.opts).state == :waiting
    end

    test "a person who may not answer sees who can, and no answer buttons", ctx do
      viewer =
        create_admin("v#{System.unique_integer([:positive])}@example.com", ctx.site.id, [
          "admin:dashboard:automation:workflow"
        ])

      MishkaAutomation.add_member!(
        %{project_id: ctx.project.id, user_id: viewer.id, role: :viewer},
        ctx.opts
      )

      {:ok, view, _html} = live(log_in(build_conn_for_host(), viewer), @root <> ctx.run.id)

      assert has_element?(view, "[data-testid=run-card-who]", "can answer this")
      refute has_element?(view, "[data-testid=run-approve]")
      refute has_element?(view, "[data-testid=run-reject]")
    end
  end

  test "an unknown run is not here, with the way back to Runs", ctx do
    {:ok, view, _html} = live(ctx.conn, @root <> Ash.UUID.generate())
    assert has_element?(view, "[data-testid=not-here]")
  end

  test "another extension's tab and fact are drawn", ctx do
    Installer.register!(MishkaAutomation.Test.RunParts, PageParts.event())
    run = run!(ctx)

    {:ok, view, _html} = live(ctx.conn, @root <> run.id <> "?tab=test_extension.trace&step=c")
    assert has_element?(view, "[data-testid=trace-tab]", "Step c")
    assert has_element?(view, "[data-testid=cost-fact]", to_string(run.number))
  end
end
