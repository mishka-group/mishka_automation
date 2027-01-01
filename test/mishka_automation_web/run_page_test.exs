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

  require Ash.Query

  alias MishkaAutomation.{RunEvent, SiteClock, StepRun}
  alias MishkaAutomation.Test.{AtWork, StaleVersion, Work}
  alias MishkaAutomationWeb.Control.Trace
  alias MishkaAutomationWeb.Decisions.Press
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Runs.Show
  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Test.Installer
  alias MishkaCmsCoreWeb.Live.Admin.PageParts

  @root "/admin/dashboard/automation/runs/"

  setup :serve_localhost!

  setup :automation_site

  setup %{site: site, admin: admin} do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)

    Work.reset()
    %{opts: [actor: admin, tenant: site.id]}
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
      "triggers" => [%{"type" => "manual"}],
      "groups" => Enum.map(steps, &%{"key" => &1["id"], "name" => &1["id"]}),
      "steps" => Enum.map(steps, &Map.put(&1, "group", &1["id"])),
      "pipes" => pipes
    }

    %{project_id: ctx.project.id, draft: draft}
    |> published_workflow!(ctx.opts)
  end

  defp run!(ctx, input \\ %{}) do
    workflow = workflow!(ctx, ["a", "b", "c"])
    run = start_run!(%{workflow_id: workflow.id, input: input}, ctx.opts)
    drain()
    MishkaAutomation.get_run!(run.id, ctx.opts)
  end

  test "What each step did marks a loop's round apart from a retry's try", ctx do
    run = run!(ctx)

    for {visit, attempt} <- [{2, 1}, {2, 2}] do
      Ash.Seed.seed!(StepRun, %{
        run_id: run.id,
        site_id: ctx.site.id,
        step_id: "b",
        type: "test.work",
        state: :succeeded,
        visit: visit,
        attempt: attempt,
        key: "b:#{visit}:#{attempt}",
        execution_id: "b:#{visit}:#{attempt}"
      })
    end

    {:ok, view, _html} = live(ctx.conn, @root <> run.id)

    assert has_element?(view, "[data-testid=run-step-round]", words("round 2"))
    assert has_element?(view, "[data-testid=run-step-try]", words("try 2"))
  end

  test "What each step did names each path step by its type, and a sandbox answer first", ctx do
    run = run!(ctx)

    seed = fn step_id, type, extra ->
      Ash.Seed.seed!(
        StepRun,
        Map.merge(
          %{
            run_id: run.id,
            site_id: ctx.site.id,
            step_id: step_id,
            type: type,
            state: :succeeded,
            visit: 1,
            attempt: 1,
            key: "#{step_id}:1:1",
            execution_id: "#{step_id}:1:1"
          },
          extra
        )
      )
    end

    steps =
      for {id, type} <- [
            {"both__fan", "fan_out"},
            {"each__loop", "for_each"},
            {"both__join", "join"},
            {"route", "condition"},
            {"tool_post", "http"},
            {"sign", "approval"}
          ],
          do: %{"id" => id, "type" => type, "name" => id}

    Ash.Seed.update!(run, %{definition: %{"steps" => steps}})

    seed.("both__fan", "fan_out", %{})
    seed.("each__loop", "for_each", %{})
    seed.("both__join", "join", %{})
    seed.("route", "condition", %{})
    seed.("tool_post", "http", %{})
    seed.("sign", "approval", %{recorded: true, outcome: "approved"})

    {:ok, view, _html} = live(ctx.conn, @root <> run.id)

    row = fn step_id ->
      view |> element("#run-step-row-#{step_row_id(run, step_id)}") |> render()
    end

    assert unmarked(row.("both__fan")) =~ "Together"
    assert unmarked(row.("each__loop")) =~ "For each"
    assert unmarked(row.("both__join")) =~ "Join"
    assert unmarked(row.("route")) =~ "Choose a path"
    refute unmarked(row.("route")) =~ ">Condition<"

    # The step record calls a step what the table calls it.
    for {id, kind} <- [
          {"route", "Choose a path"},
          {"tool_post", "Tool call"},
          {"each__loop", "For each"}
        ] do
      {:ok, record, _html} = live(ctx.conn, @root <> run.id <> "?step=" <> id)
      assert has_element?(record, "[data-testid=run-record-type]", kind)
      assert unmarked(row.(id)) =~ kind
    end

    assert unmarked(
             view
             |> element("#run-step-row-#{step_row_id(run, "sign")} [data-testid=run-step-result]")
             |> render()
           ) =~ "Approved (sandbox)"
  end

  # The page has heard all that was sent before this. It reads the run again by a message of its own
  # (`LivePage.soon/2`), which now stands before whatever the test asks next.
  defp heard(view), do: view |> render() |> then(fn _html -> :ok end)

  defp step_row_id(run, step_id) do
    StepRun
    |> Ash.Query.filter(run_id == ^run.id and step_id == ^step_id)
    |> Ash.read_one!(authorize?: false, tenant: run.site_id)
    |> Map.fetch!(:id)
  end

  test "Try in the sandbox opens Run now with this run's input and the sandbox on, and starts it",
       ctx do
    run = run!(ctx, %{"topic" => "pricing", "limit" => 5})
    {:ok, view, _html} = live(ctx.conn, @root <> run.id)

    view |> element("[data-testid=run-try-sandbox]") |> render_click()

    form = "#run-again-form-1-form"
    assert has_element?(view, ~s(#{form} input[value="pricing"]))
    assert has_element?(view, ~s(#{form} input[value="5"]))
    refute has_element?(view, ~s(#{form} [data-key="input"]))
    assert has_element?(view, ~s(#{form} input[type=checkbox][name$="[sandbox]"][checked]))

    view |> form(form, %{"form" => %{"input" => %{"topic" => "refunds"}}}) |> render_submit()

    [tried] =
      MishkaAutomation.Run
      |> Ash.Query.filter(workflow_id == ^run.workflow_id and id != ^run.id)
      |> Ash.read!(ctx.opts)

    assert tried.sandbox
    assert tried.input["topic"] == "refunds"
  end

  test "Run again of a live version that no longer builds says why, and starts nothing", ctx do
    run = run!(ctx)
    run.workflow_id |> MishkaAutomation.get_workflow!(ctx.opts) |> StaleVersion.make!()
    {:ok, view, _html} = live(ctx.conn, @root <> run.id)

    view |> element("[data-testid=run-again]") |> render_click()

    ExUnit.CaptureLog.capture_log(fn ->
      view |> form("#run-again-form-1-form") |> render_submit()
    end)

    assert has_element?(view, "#run-again-form-1-form [role=alert]", StaleVersion.refusal())

    assert [_only] =
             MishkaAutomation.Run
             |> Ash.Query.filter(workflow_id == ^run.workflow_id)
             |> Ash.read!(ctx.opts)
  end

  test "Try in the sandbox fills Stand-in outputs with this run's answers; Run again has none",
       ctx do
    run = run!(ctx)
    {:ok, view, _html} = live(ctx.conn, @root <> run.id)
    form = "#run-again-form-1-form"

    view |> element("[data-testid=run-again]") |> render_click()
    refute has_element?(view, ~s(#{form} textarea[name="form[stand_ins]"]))

    {:ok, view, _html} = live(ctx.conn, @root <> run.id)
    view |> element("[data-testid=run-try-sandbox]") |> render_click()
    assert has_element?(view, ~s(#{form} textarea[name="form[stand_ins]"]), words(~s("outcome")))
    assert has_element?(view, ~s(#{form} textarea[name="form[stand_ins]"]), words(~s("a")))
    assert unmarked(render(view)) =~ "Stand-in outputs"

    view
    |> form(form, %{
      "form" => %{"stand_ins" => ~s({"b": {"outcome": "ok", "output": {"made": 1}}})}
    })
    |> render_submit()

    [tried] =
      MishkaAutomation.Run
      |> Ash.Query.filter(workflow_id == ^run.workflow_id and id != ^run.id)
      |> Ash.read!(ctx.opts)

    assert tried.stand_ins == %{"b" => %{"outcome" => "ok", "output" => %{"made" => 1}}}
    drain()
    {:ok, tried_view, _html} = live(ctx.conn, @root <> tried.id)

    assert has_element?(
             tried_view,
             "[data-testid=run-would]",
             words(~s("Step b" answered its stand-in: ok))
           )
  end

  test "a finished try says which answers were samples, to a master and to the site's admin",
       ctx do
    step = fn id, name, type, settings ->
      %{"id" => id, "group" => "go", "type" => type, "name" => name, "settings" => settings}
    end

    draft = %{
      "meta" => %{"name" => "Tells"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "go", "name" => "Go"}],
      "steps" => [
        step.("save", "Save it", "cms.tool_call", %{
          "tool" => "knowledge.save",
          "args" => %{"title" => "Hours", "text" => "Nine to five"}
        }),
        step.("tell", "Tell them", "http", %{"url" => "https://example.com/", "method" => "POST"})
      ]
    }

    workflow =
      create_workflow!(%{project_id: ctx.project.id, name: "Tells", draft: draft}, ctx.opts)

    run = start_run!(%{workflow_id: workflow.id, sandbox: true, input: %{}}, ctx.opts)
    drain()

    for conn <- [ctx.conn, narrow_conn(ctx.site, ["admin:dashboard:automation:*"])] do
      {:ok, view, _html} = live(conn, @root <> run.id)

      listed =
        view
        |> element("[data-testid=run-would]")
        |> render()
        |> unmarked()
        |> String.replace("&quot;", ~s("))

      assert listed =~ ~s("Save it" would have run: recorded, not done. Its answer is a sample.)
      assert listed =~ ~r/"Tell them" would have run: recorded, not done\s*</

      refute has_element?(view, "[data-testid=run-sandbox-text]", "Every read was real")
      assert has_element?(view, "[data-testid=run-sandbox-text]", "A step not named here ran")
    end
  end

  test "with the sandbox turned off, Stand-in outputs hide and a real run starts without them",
       ctx do
    run = run!(ctx)
    {:ok, view, _html} = live(ctx.conn, @root <> run.id)
    form = "#run-again-form-1-form"

    view |> element("[data-testid=run-try-sandbox]") |> render_click()
    assert has_element?(view, ~s(#{form} textarea[name="form[stand_ins]"]))

    view |> form(form, %{"form" => %{"sandbox" => "false"}}) |> render_change()
    refute has_element?(view, ~s(#{form} textarea[name="form[stand_ins]"]))

    view |> form(form) |> render_submit()

    [started] =
      MishkaAutomation.Run
      |> Ash.Query.filter(workflow_id == ^run.workflow_id and id != ^run.id)
      |> Ash.read!(ctx.opts)

    refute started.sandbox
    assert started.stand_ins == %{}
  end

  test "Run again leaves out a value the run's record hides, and asks for it again", ctx do
    run = run!(ctx, %{"topic" => "pricing", "api_token" => "s3cret-value"})
    {:ok, view, _html} = live(ctx.conn, @root <> run.id)
    view |> element("[data-testid=run-again]") |> render_click()

    form = "#run-again-form-1-form"
    assert has_element?(view, ~s(#{form} input[value="pricing"]))
    assert has_element?(view, ~s(#{form} input[placeholder="Hidden, type it again"]))
    refute view |> element(form) |> render() =~ "s3cret-value"
  end

  test "a run whose last step wrote a warning says it in its banner, not Finished well", ctx do
    workflow = fn level ->
      log = %{
        "id" => "say",
        "group" => "say",
        "type" => "flow.log",
        "name" => "Say why",
        "settings" => %{"level" => level, "message" => "Nothing was made of {{input.url}}"}
      }

      draft = %{
        "meta" => %{"name" => "Says why"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "say", "name" => "Say"}],
        "steps" => [log]
      }

      published_workflow!(%{project_id: ctx.project.id, draft: draft}, ctx.opts)
    end

    opened = fn level ->
      input = %{"url" => "https://a.example/<b>?token=t0k-ended"}
      run = start_run!(%{workflow_id: workflow.(level).id, input: input}, ctx.opts)
      drain()
      {:ok, view, html} = live(ctx.conn, @root <> run.id)
      refute html =~ "t0k-ended"
      assert has_element?(view, "[data-testid=run-panel][data-panel=finished]")
      view
    end

    warned = opened.("warn")
    assert has_element?(warned, "[data-testid=run-panel-title]", "Finished with a warning")

    assert has_element?(
             warned,
             "[data-testid=run-ended-on]",
             "Nothing was made of https://a.example/<b>"
           )

    refute has_element?(warned, "[data-testid=run-made]")
    assert has_element?(warned, "[data-testid=run-finished-text]")

    well = opened.("info")
    assert has_element?(well, "[data-testid=run-panel-title]", "Finished well")
    refute has_element?(well, "[data-testid=run-ended-on]")
  end

  test "a finished run draws each step done, its panel, its facts and its journal", ctx do
    run = run!(ctx)
    {:ok, view, _html} = live(ctx.conn, @root <> run.id)

    for id <- ["a", "b", "c"] do
      assert has_element?(view, ~s([data-testid=run-lane-step-#{id}][data-state=done]))
    end

    # On a phone its one column stays inside the page: the wide table of steps scrolls in its card.
    assert has_element?(view, ~s|[data-testid=run-lower][class~="grid-cols-[minmax(0,1fr)]"]|)
    assert has_element?(view, "[data-testid=run-panel][data-panel=finished]")
    assert has_element?(view, "[data-testid=run-made]", "The last step handed on its result")
    assert has_element?(view, "[data-testid=run-fact-workflow]", "Three steps")
    assert has_element?(view, "[data-testid=run-again]")

    assert has_element?(
             view,
             ~s([data-testid=run-open-workflow][href="#{MishkaAutomationWeb.Routes.workflow_path(run.workflow_id)}"]),
             "Open the workflow"
           )

    refute has_element?(view, "[data-testid=run-open-builder]")
    assert has_element?(view, "[data-testid=run-fact-level]", "Level ")
    assert has_element?(view, "[data-testid=run-budget-spent]", "spent")
    refute has_element?(view, "[data-testid=cost-sample]")

    assert has_element?(
             view,
             ~s([data-testid=run-fact-link-checks][href="#{MishkaAutomationWeb.Routes.workflow_path(run.workflow_id, "checks")}"])
           )

    assert has_element?(view, "[data-testid=run-step-cost]")
    refute has_element?(view, "[data-testid=run-stop]")
    assert render_async(view) =~ "Run finished well"
    assert has_element?(view, "[data-testid=run-step-row]")
  end

  test "Config lists a card's evidence and a condition's rules, one line for each", ctx do
    evidence = [
      %{"label" => "Checked by", "value" => "Sara"},
      %{"label" => "Order", "value" => "{{input.order}}"}
    ]

    ask = %{"prompt" => "Go?", "answered_by" => ["role:publisher"], "evidence" => evidence}

    rules = [
      %{"path" => "input.topic", "op" => "eq", "value" => "garden"},
      %{"path" => "input.note", "op" => "empty"}
    ]

    draft = %{
      "meta" => %{"name" => "Ask and pick"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "pick",
          "group" => "main",
          "type" => "condition",
          "name" => "Pick",
          "settings" => %{"rules" => rules}
        },
        %{
          "id" => "ask",
          "group" => "main",
          "type" => "approval",
          "name" => "Ask",
          "settings" => ask
        }
      ]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, ctx.opts)
    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
    drain()

    row = "[data-testid=run-config-row]"
    {:ok, view, _html} = live(ctx.conn, @root <> run.id <> "?step=ask&tab=config")
    assert has_element?(view, row <> " dt", "Evidence")
    assert has_element?(view, row <> " dd div", "Checked by: Sara")
    assert has_element?(view, row <> " dd div", "Order: {{input.order}}")

    {:ok, view, _html} = live(ctx.conn, @root <> run.id <> "?step=pick&tab=config")
    assert has_element?(view, row <> " dt", "Rules")
    assert has_element?(view, row <> " dd div", "input.topic is equal to garden")
    assert has_element?(view, row <> " dd div", ~r/^\s*input.note is empty\s*$/)
  end

  test "Config lists the settings the step ran with in its type's words, and draws no form",
       ctx do
    draft = %{
      "meta" => %{"name" => "Wait a minute"},
      "triggers" => [%{"type" => "manual"}],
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
      |> published_workflow!(ctx.opts)

    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
    drain()

    {:ok, view, _html} = live(ctx.conn, @root <> run.id <> "?step=pause&tab=config")

    # The step is named as its author wrote it.
    assert unmarked(render(view)) =~ "Waits until its time: Pause"
    assert has_element?(view, "[data-testid=run-config-row] dt", "Wait for (seconds)")
    assert has_element?(view, "[data-testid=run-config-row] dd", "60")
    refute has_element?(view, "[data-testid=run-config] dt", ~r/^\s*seconds\s*$/)
    refute has_element?(view, "[data-testid=run-config] form")
    refute has_element?(view, "[data-testid=run-config] input")
  end

  test "Config names who answers a question and lists its form's fields, with no id and no JSON",
       ctx do
    form = %{
      "fields" => [
        %{"name" => "amount", "label" => "How much", "type" => "integer", "required" => true},
        %{"name" => "why", "label" => "Why", "type" => "text"}
      ]
    }

    draft = %{
      "meta" => %{"name" => "Ask"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "ask",
          "group" => "main",
          "type" => "question",
          "name" => "Ask",
          "settings" => %{
            "prompt" => "How much?",
            "answered_by" => ["user:" <> ctx.admin.id, "role:editor"],
            "form" => form
          }
        }
      ]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, ctx.opts)
    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
    drain()

    {:ok, view, _html} = live(ctx.conn, @root <> run.id <> "?step=ask&tab=config")
    config = view |> element("[data-testid=run-config]") |> render() |> unmarked()

    assert config =~ MishkaAutomation.People.display(ctx.admin)
    assert config =~ "Anyone in the project who is at least editor"
    assert config =~ "How much · Whole number · needed"
    assert config =~ "Why · Long text"
    refute config =~ ctx.admin.id
    refute config =~ "fields"
  end

  test "Run again starts the run and opens it", ctx do
    run = run!(ctx)
    {:ok, view, _html} = live(ctx.conn, @root <> run.id)
    view |> element("[data-testid=run-again]") |> render_click()
    view |> form("#run-again-form-1-form") |> render_submit()

    {path, _flash} = assert_redirect(view)

    assert [again] =
             MishkaAutomation.Run
             |> Ash.Query.filter(workflow_id == ^run.workflow_id and id != ^run.id)
             |> Ash.read!(ctx.opts)

    assert path == @root <> again.id
  end

  test "the Cost tab shows a step's model calls, tool calls, attempts and cost", ctx do
    run = run!(ctx)
    {:ok, view, _html} = live(ctx.conn, @root <> run.id <> "?step=a&tab=cost")
    render_async(view)

    for key <- ~w(model tools tries cost),
        do: assert(has_element?(view, "[data-testid=run-cost-#{key}]"))

    assert has_element?(view, "[data-testid=run-cost-model]", "no model")
    assert has_element?(view, "[data-testid=run-cost-tries]", "no retry")
    assert has_element?(view, "[data-testid=run-cost-cost]", "$0.000")
    refute has_element?(view, "[data-testid=run-calls]")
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

  test "Input and output are names and values, a person by name, the whole as JSON behind a press",
       ctx do
    run = run!(ctx, %{"topic" => "Garden", "answered_by" => ctx.admin.id, "api_key" => "sk-1"})
    {:ok, view, _html} = live(ctx.conn, @root <> run.id <> "?step=a&tab=io")
    rows = "[data-testid=run-io-input] [data-testid=run-io-row]"

    assert has_element?(view, "[data-testid=run-io-input] h5", "What the run started with")
    assert has_element?(view, rows, "Garden")
    assert has_element?(view, rows, MishkaAutomation.People.display(ctx.admin))
    refute has_element?(view, rows, ctx.admin.id)
    refute render(view) =~ "sk-1"

    json = "[data-testid=run-io-input] details[data-testid=run-io-input-json]:not([open])"
    assert has_element?(view, json, "Show as JSON")
    assert has_element?(view, json, ~s("topic": "Garden"))
  end

  test "what is empty is left out of what a step received, inside a value too; the JSON holds it",
       ctx do
    fields = [
      %{"name" => "Colour", "help" => "", "choices" => nil, "most" => nil, "needed" => false},
      %{"name" => "", "choices" => []}
    ]

    run = run!(ctx, %{"fields" => fields, "count" => 0, "note" => ""})
    {:ok, view, _html} = live(ctx.conn, @root <> run.id <> "?step=a&tab=io")
    rows = "[data-testid=run-io-input] [data-testid=run-io-row]"

    assert has_element?(view, rows, "Colour")
    assert has_element?(view, rows, "needed")
    assert has_element?(view, rows, "0")
    for empty <- ~w(help choices most note), do: refute(has_element?(view, rows, empty))
    for empty <- ["nothing", "an empty text"], do: refute(has_element?(view, rows, empty))

    json = "[data-testid=run-io-input] details[data-testid=run-io-input-json]"
    assert has_element?(view, json, ~s("help": ""))
  end

  test "a long value is cut, and Show all brings the rest of it", ctx do
    run = run!(ctx, %{"text" => String.duplicate("a", 1_500) <> " the end"})
    {:ok, view, _html} = live(ctx.conn, @root <> run.id <> "?step=a&tab=io")
    row = "[data-testid=run-io-input] [data-testid=run-io-row]"

    refute has_element?(view, row, "the end")
    view |> element("[data-testid=run-io-input-all]") |> render_click()
    assert has_element?(view, row, "the end")
  end

  test "the log is still there after another tab", ctx do
    run = run!(ctx)
    {:ok, view, _html} = live(ctx.conn, @root <> run.id <> "?step=a&tab=log")
    assert has_element?(view, "[data-testid=run-log-line]")

    assert has_element?(
             view,
             "[data-testid=run-tabs-strip] a[data-testid=run-tabs-log][aria-current=page]"
           )

    view |> element("[data-testid=run-tabs-cost]") |> render_click()
    assert has_element?(view, "a[data-testid=run-tabs-cost][aria-current=page]")
    refute has_element?(view, "[data-testid=run-log-line]")

    view |> element("[data-testid=run-tabs-log]") |> render_click()
    assert has_element?(view, "[data-testid=run-log-line]")
  end

  test "the log and the journal say their times in the site's time zone, and name it", ctx do
    site_zone!(ctx, "Asia/Kolkata")

    run = run!(ctx)
    {:ok, view, _html} = live(ctx.conn, @root <> run.id <> "?step=a&tab=log")
    render_async(view)

    {:ok, journal} = Show.journal(run, ctx.admin)
    line = hd(journal)
    local = Trace.clock(line.at, "Asia/Kolkata")
    refute local == Calendar.strftime(line.at, "%H:%M:%S")

    assert has_element?(
             view,
             "[data-testid=run-journal-zone]",
             words("Times in #{SiteClock.zone_name("Asia/Kolkata")}")
           )

    assert has_element?(
             view,
             "[data-testid=run-journal-line]",
             words(local <> " " <> line.message)
           )

    [first | _rest] =
      RunEvent
      |> Ash.Query.for_read(:of_step, %{step_run_id: step_run_id(ctx, run, "a")}, ctx.opts)
      |> Ash.read!()

    assert has_element?(
             view,
             "[data-testid=run-log-line]",
             words(Trace.clock(first.at, "Asia/Kolkata"))
           )

    {:ok, started} = DateTime.shift_zone(run.inserted_at, "Asia/Kolkata")
    sub = view |> element("[data-testid=run-sub]") |> render()
    assert unmarked(sub) =~ "at " <> Calendar.strftime(started, "%H:%M")
    refute unmarked(sub) =~ "at " <> Calendar.strftime(run.inserted_at, "%H:%M")

    days = MishkaAutomation.Settings.SiteLimits.journal_days(ctx.site.id)
    {:ok, until} = DateTime.shift_zone(DateTime.add(run.inserted_at, days, :day), "Asia/Kolkata")
    assert unmarked(render(view)) =~ Localized.date(until, :MMMd) <> ", #{days} days"
  end

  defp step_run_id(ctx, run, step_id) do
    StepRun
    |> Ash.Query.filter(run_id == ^run.id and step_id == ^step_id)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
    |> Map.fetch!(:id)
  end

  test "what a step sent back made again is one line, as its last round says it, with its rounds",
       ctx do
    run = run!(ctx)

    first =
      Ash.get!(StepRun, step_run_id(ctx, run, "c"), tenant: ctx.site.id, authorize?: false)

    said = fn text, link -> %{"text" => text, "detail" => "stand-in", "link" => link} end
    other = said.("Another task", "/admin/jobs/2")

    Ash.Seed.update!(first, %{output: %{"made" => [said.("The task", "/admin/jobs/1"), other]}})

    Ash.Seed.seed!(StepRun, %{
      site_id: ctx.site.id,
      run_id: run.id,
      step_id: "c",
      type: first.type,
      visit: 2,
      key: first.key <> ":2",
      execution_id: first.execution_id <> ":2",
      state: first.state,
      outcome: first.outcome,
      output: %{"made" => [said.("The task, again", "/admin/jobs/1")]}
    })

    {:ok, view, _html} = live(ctx.conn, @root <> run.id)

    assert has_element?(view, "[data-testid=run-made-line]", "The task, again")

    assert view |> element("[data-testid=run-made]") |> render() |> unmarked() =~
             "stand-in · 2 rounds"

    links =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=run-made-link]")
      |> LazyHTML.attribute("href")

    assert links == ["/admin/jobs/1", "/admin/jobs/2"]
  end

  test "a finished run lists what its steps made, a link only to a path of the site", ctx do
    run = run!(ctx)

    made = [
      %{"text" => "A post was published", "detail" => "post 7", "link" => "/admin/blog/7"},
      %{"text" => "A request was answered", "link" => "//evil.example/x"},
      %{"text" => "An email was sent to ana@example.org"}
    ]

    StepRun
    |> Ash.get!(step_run_id(ctx, run, "c"), tenant: ctx.site.id, authorize?: false)
    |> Ash.Seed.update!(%{output: %{"made" => made}})

    {:ok, view, _html} = live(ctx.conn, @root <> run.id)

    refute has_element?(view, "[data-testid=run-made]", "The last step handed on its result")
    assert has_element?(view, ~s([data-testid=run-made-link][href="/admin/blog/7"]), "published")
    assert has_element?(view, "[data-testid=run-made-line]", "post 7")
    assert has_element?(view, "[data-testid=run-made-line]", "A request was answered")
    refute has_element?(view, ~s([data-testid=run-made-link][href^="//"]))
    assert has_element?(view, "[data-testid=run-made-line]", "An email was sent")
  end

  test "Restart from a step says why when the run stands at no step", ctx do
    run = run!(ctx)

    MishkaAutomation.Repo.query!(
      "UPDATE mishka_automation_runs SET current_step_id = NULL WHERE id = $1",
      [Ecto.UUID.dump!(run.id)]
    )

    {:ok, view, _html} = live(ctx.conn, @root <> run.id)

    refute has_element?(view, "[data-testid=run-restart]")
    render_click(view, "restart", %{})
    assert render(view) =~ "so there is none to start from"
  end

  @tag :capture_log
  test "a run that stored a raw engine error reads as a sentence, never the exception", ctx do
    run = run!(ctx, %{"fail_once" => ["b"]})

    MishkaAutomation.Repo.query!(
      "UPDATE mishka_automation_runs SET current_step_id = NULL, error = $2 WHERE id = $1",
      [
        Ecto.UUID.dump!(run.id),
        "Bread Crumbs:\n  > Exception raised in: MishkaAutomation.Run.advance\n\n* ** (KeyError) key \"x\" not found"
      ]
    )

    MishkaAutomation.Repo.query!(
      "UPDATE mishka_automation_run_events SET message = $2 WHERE run_id = $1 AND kind = 'run_failed'",
      [
        Ecto.UUID.dump!(run.id),
        "Bread Crumbs:\n  > Exception raised in: MishkaAutomation.Run.advance\n\n* ** (KeyError) key \"x\" not found"
      ]
    )

    {:ok, view, _html} = live(ctx.conn, @root <> run.id)
    html = render(view)
    refute html =~ "KeyError"
    refute html =~ "Bread Crumbs"
    assert html =~ "The engine stopped on an error of its own"
    assert has_element?(view, "[data-testid=run-journal-line]", "The engine stopped on an error")
    refute view |> element("[data-testid=run-journal-copy]") |> render() =~ "KeyError"

    assert MishkaAutomation.Engine.Errors.message(
             Ash.Error.to_error_class(%KeyError{key: "x", term: %{}})
           ) == "The engine stopped on an error of its own. The server log has the details."
  end

  @tag :capture_log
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

  test "a run another run's step started links to that run, and that run links back", ctx do
    child = workflow!(ctx, ["a"])

    draft = %{
      "meta" => %{"name" => "Parent"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [
        %{
          "id" => "sub",
          "type" => "flow.subflow",
          "name" => "Run the child",
          "group" => "g",
          "settings" => %{"workflow_id" => child.id}
        }
      ]
    }

    parent = published_workflow!(%{project_id: ctx.project.id, draft: draft}, ctx.opts)
    run = start_run!(%{workflow_id: parent.id}, ctx.opts)
    drain()

    run = Ash.load!(run, :child_runs, ctx.opts)
    [started] = run.child_runs

    {:ok, view, _html} = live(ctx.conn, @root <> run.id)
    assert has_element?(view, "[data-testid=run-fact-child_run_#{started.id}]", "Three steps")
    assert has_element?(view, ~s(a[href="#{@root}#{started.id}"]))

    {:ok, child_view, _html} = live(ctx.conn, @root <> started.id)
    assert has_element?(child_view, "[data-testid=run-fact-parent_run]", "Parent")
    assert has_element?(child_view, "[data-testid=run-fact-trigger]", "Another workflow")
    assert has_element?(child_view, ~s(a[href="#{@root}#{run.id}"]))
    assert has_element?(child_view, "[data-testid=run-fact-started_by]", "Run #")
  end

  describe "a Lua script step" do
    defp script_run!(ctx, code) do
      draft = %{
        "meta" => %{"name" => "Count stock"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "main", "name" => "Main"}],
        "steps" => [
          %{
            "id" => "count",
            "group" => "main",
            "type" => "script.lua",
            "name" => "Count stock",
            "settings" => %{"code" => code},
            "retry" => %{"max_attempts" => 1}
          }
        ]
      }

      workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, ctx.opts)
      run = start_run!(%{workflow_id: workflow.id, input: %{"items" => 3}}, ctx.opts)
      drain()
      run
    end

    test "shows what the script handed on and the lines it logged", ctx do
      code = """
      local data = input()
      log('counted')
      return { total = data.input.items * 2 }
      """

      run = script_run!(ctx, code)
      {:ok, view, _html} = live(ctx.conn, @root <> run.id <> "?step=count&tab=io")

      assert has_element?(view, "[data-testid=run-lane-step-count][data-state=done]")
      assert has_element?(view, "[data-testid=run-io-output]", ~s("total": 6))
      assert has_element?(view, "[data-testid=run-io-output]", "counted")
    end

    test "hides a secret it handed on and logged, and keeps a count of tokens", ctx do
      code = """
      log('sent with token=' .. 't0k-' .. 'logged')
      return { api_key = 'sk-' .. 'handed', deep = { token = 't0k-' .. 'deep' }, tokens_in = 12 }
      """

      run = script_run!(ctx, code)

      {:ok, view, html} = live(ctx.conn, @root <> run.id <> "?step=count&tab=io")
      for secret <- ~w(sk-handed t0k-deep t0k-logged), do: refute(html =~ secret)
      assert has_element?(view, "[data-testid=run-io-output]", "sent with token=[hidden]")
      assert has_element?(view, "[data-testid=run-io-output]", ~s("tokens_in": 12))

      view |> element("[data-testid=run-try-sandbox]") |> render_click()
      refute render(view) =~ "sk-handed"
    end

    @tag :capture_log
    test "a script that raised says why in one sentence, never the VM's dump", ctx do
      run = script_run!(ctx, "error('no stock left')")
      {:ok, view, _html} = live(ctx.conn, @root <> run.id)

      assert has_element?(view, "[data-testid=run-panel][data-panel=failed]", "Failed at")
      assert has_element?(view, "[data-testid=run-lane-step-count][data-state=fail]")

      assert has_element?(
               view,
               "[data-testid=run-error-detail]",
               "The script failed: Lua runtime error: no stock left"
             )

      refute has_element?(view, "[data-testid=run-error-detail]", "lua_error")
    end
  end

  test "Stop asks first, then the run is stopped by the person", ctx do
    workflow = workflow!(ctx, ["a", "b"])
    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
    {:ok, view, _html} = live(ctx.conn, @root <> run.id)

    view |> element("[data-testid=run-stop]") |> render_click()
    assert unmarked(render(view)) =~ "Stop run #"
    render_submit(view, "question_confirm", %{})

    assert MishkaAutomation.get_run!(run.id, ctx.opts).state == :cancelled
    assert has_element?(view, "[data-testid=run-panel][data-panel=stopped]")
  end

  describe "a run stopped while its step works" do
    setup do
      :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.AtWorkSteps)
      AtWork.listen()
    end

    defp at_work!(ctx) do
      step = %{"id" => "send", "group" => "main", "type" => "test.at_work", "name" => "Send"}

      draft = %{
        "meta" => %{"name" => "Send it"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "main", "name" => "Main"}],
        "steps" => [step, %{step | "id" => "next", "name" => "Next"}]
      }

      workflow =
        %{project_id: ctx.project.id, draft: draft}
        |> published_workflow!(ctx.opts)
        |> at_level!(4)

      run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
      jobs = Task.async(fn -> drain() end)
      assert_receive {:at_work, "send", working}
      {run, jobs, working}
    end

    test "both windows say it is stopped, before the step ends and after, and what may have left",
         ctx do
      {run, jobs, working} = at_work!(ctx)
      master = create_user_with_permissions!(["admin:dashboard:*"])
      {:ok, mine, _html} = live(ctx.conn, @root <> run.id)
      {:ok, theirs, _html} = live(build_conn_for_host() |> log_in(master), @root <> run.id)

      Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, MishkaAutomation.Topics.run_events(run.id))
      mine |> element("[data-testid=run-stop]") |> render_click()
      render_submit(mine, "question_confirm", %{})
      assert_receive %Phoenix.Socket.Broadcast{payload: %{data: %{kind: "run_cancelled"}}}

      stopped = fn view ->
        settled(view)
        assert has_element?(view, "[data-testid=run-panel][data-panel=stopped]")
        assert has_element?(view, "[data-testid=run-lane-step-send][data-state=stopped]")
        assert has_element?(view, "[data-testid=run-stopped-at-work]", "may still have got the")
        refute has_element?(view, "[data-testid=run-stop]")
      end

      for view <- [mine, theirs], do: stopped.(view)

      AtWork.finish(working, {:ok, %{outcome: "ok", output: %{"n" => 1}}})
      Task.await(jobs)
      drain(scheduled: true)
      assert_receive %Phoenix.Socket.Broadcast{payload: %{data: %{kind: "step_late"}}}

      for view <- [mine, theirs] do
        stopped.(view)
        assert has_element?(view, "[data-testid=run-journal-line]", "Nothing followed")
      end
    end

    @tag :capture_log
    test "a Stop that comes after the end says so", ctx do
      {run, jobs, working} = at_work!(ctx)
      {:ok, view, _html} = live(ctx.conn, @root <> run.id)
      AtWork.finish(working, {:error, %{message: "Never.", retryable: false}})
      Task.await(jobs)

      render_hook(view, "do_stop", %{})
      render(view)
      assert has_element?(view, "[data-role=gervaz-toast][data-tone=error]", "had already ended")
      assert has_element?(view, "[data-testid=run-panel][data-panel=failed]")
      refute has_element?(view, "[data-testid=run-stopped-at-work]")
    end
  end

  test "a Stop the run refuses says the rule's sentence in the toast, never \"Validation failed\"",
       ctx do
    workflow = workflow!(ctx, ["a", "b"])
    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
    {:ok, view, _html} = live(ctx.conn, @root <> run.id)

    render_hook(view, "do_stop", %{"reason" => String.duplicate("a", 501)})
    render(view)

    toast = view |> element("[data-role=gervaz-toast][data-tone=error]") |> render()
    refute toast =~ "Validation failed"
    assert toast =~ "Why (shown on the run) length must be less than or equal to 500"
    refute MishkaAutomation.get_run!(run.id, ctx.opts).state == :cancelled
  end

  test "lines appear without a reload as the run moves", ctx do
    workflow = workflow!(ctx, ["a"])
    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
    {:ok, view, _html} = live(ctx.conn, @root <> run.id)
    render_async(view)
    refute render(view) =~ "Run finished well"

    Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, MishkaAutomation.Topics.run_events(run.id))
    drain()
    assert_receive %Phoenix.Socket.Broadcast{payload: %{data: %{kind: "run_finished"}}}
    heard(view)

    assert render(view) =~ "Run finished well"
    assert has_element?(view, "[data-testid=run-panel][data-panel=finished]")
  end

  test "its workflow renamed shows without a reload; another workflow's change reads nothing",
       ctx do
    run = run!(ctx)
    other = workflow!(ctx, ["a"])
    {:ok, view, _html} = live(ctx.conn, @root <> run.id)
    render_async(view)
    ref = watch_telemetry([MishkaCmsCoreWeb.Live.Admin.LivePage.settled_event()])

    MishkaAutomation.update_workflow_settings!(other, %{name: "Somebody else"}, ctx.opts)
    settled(view)
    refute_received {_event, ^ref, _measurements, %{page: Show}}

    run.workflow_id
    |> MishkaAutomation.get_workflow!(ctx.opts)
    |> MishkaAutomation.update_workflow_settings!(%{name: "Restock shelves"}, ctx.opts)

    assert_receive {_event, ^ref, _measurements, %{page: Show}}
    assert render(view) =~ "Restock shelves"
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
    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)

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
    refute has_element?(view, "[data-testid=run-open-builder]")
    refute has_element?(view, "[data-testid=run-change-step]")
  end

  test "a run held by its step's look names the look on its card", ctx do
    draft = %{
      "meta" => %{"name" => "Looked"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "a",
          "group" => "main",
          "type" => "test.work",
          "name" => "Do a",
          "review" => "result",
          "retry" => %{"max_attempts" => 1}
        }
      ]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, ctx.opts)
    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
    drain()

    {:ok, view, _html} = live(ctx.conn, @root <> run.id)
    assert has_element?(view, "[data-testid=run-card-look]", "Its Guard: a look at its result")
  end

  test "one press answers one card: the run's next card cannot be answered in its first moment",
       ctx do
    ask = fn id, name ->
      %{
        "id" => id,
        "group" => "main",
        "type" => "approval",
        "name" => name,
        "settings" => %{"prompt" => "Go on?", "answered_by" => ["role:publisher"]}
      }
    end

    draft = %{
      "meta" => %{"name" => "Asks twice"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [ask.("one", "Approve the text"), ask.("two", "Approve the price")]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, ctx.opts)
    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
    drain()

    open = fn ->
      MishkaAutomation.Wait
      |> Ash.Query.filter(run_id == ^run.id and state == :open)
      |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
    end

    {:ok, view, _html} = live(ctx.conn, @root <> run.id)
    first = open.()
    assert has_element?(view, "[data-testid=run-approve]:not([disabled])")
    view |> element("[data-testid=run-approve]") |> render_click()
    drain()
    heard(view)

    second = open.()
    refute second.id == first.id
    assert has_element?(view, "[data-testid=run-approve][disabled]")

    # The second click of a double click, sent for the first card or for the one just drawn.
    for card <- [first, second], event <- ["approve", "do_approve"] do
      press = %{"id" => card.id, "version" => to_string(Press.version(card))}
      render_click(view, event, press)
    end

    assert open.().id == second.id

    send(view.pid, {:card_guard_over, second.id})
    _ = render(view)
    view |> element("[data-testid=run-approve]") |> render_click()
    drain()
    assert MishkaAutomation.get_run!(run.id, ctx.opts).state == :succeeded
  end

  describe "a run that waits for a person" do
    setup ctx do
      draft = %{
        "meta" => %{"name" => "Ask first"},
        "triggers" => [%{"type" => "manual"}],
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
            "effect" => "outside",
            "retry" => %{"max_attempts" => 1}
          }
        ]
      }

      workflow =
        %{project_id: ctx.project.id, draft: draft}
        |> published_workflow!(ctx.opts)

      run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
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

    test "the card says what a yes leads to and how long is left", ctx do
      {:ok, view, _html} = live(ctx.conn, @root <> ctx.run.id)

      assert has_element?(
               view,
               "[data-testid=run-card-context]",
               words(~s(If you approve, "After" reaches outside the site.))
             )

      line = view |> element("[data-testid=run-card-context]") |> render() |> unmarked()
      assert line =~ ~r/reaches outside the site\.\s*<time[^>]*>23 h 59 min<\/time> left\./
    end

    test "Reject asks the kind and the words as Decisions does, then stops the run", ctx do
      {:ok, view, _html} = live(ctx.conn, @root <> ctx.run.id)

      view |> element("[data-testid=run-reject]") |> render_click()
      assert has_element?(view, "[id^=reject-form]", words("It should not do this"))
      reject(view, %{"note" => " ", "reason_kind" => "should_not"})
      assert has_element?(view, "[id^=reject-form]", words("A refusal needs a reason"))
      assert MishkaAutomation.get_run!(ctx.run.id, ctx.opts).state == :waiting

      reject(view, %{"note" => "Not ours to send.", "reason_kind" => "should_not"})
      assert %{reason_kind: :should_not, answer: %{"note" => "Not ours to send."}} = card(ctx)
      drain()
      assert MishkaAutomation.get_run!(ctx.run.id, ctx.opts).state == :cancelled

      # The run it stopped says who did.
      text = "[data-testid=run-stopped-text]"
      {:ok, mine, _html} = live(ctx.conn, @root <> ctx.run.id)
      assert has_element?(mine, text, "You rejected its card")

      master = create_user_with_permissions!(["*"], site_id: nil)
      {:ok, theirs, _html} = live(log_in(build_conn_for_host(), master), @root <> ctx.run.id)
      assert theirs |> element(text) |> render() |> unmarked() =~ "Boss rejected its card"
    end

    test "a card that changed while its refusal was written is not answered", ctx do
      {:ok, view, _html} = live(ctx.conn, @root <> ctx.run.id)
      view |> element("[data-testid=run-reject]") |> render_click()

      card = card(ctx)
      changed = Map.put(card.decision, "title", "Send it to everyone?")
      Ash.Seed.update!(card, %{decision: changed}, tenant: ctx.site.id)

      reject(view, %{"note" => "Not ours to send.", "reason_kind" => "should_not"})

      assert has_element?(
               view,
               "[id^=reject-form]",
               words("This card changed while you read it.")
             )

      assert card(ctx).state == :open
    end

    defp reject(view, values),
      do: view |> form("[id^=reject-form] form") |> render_submit(%{"form" => values})

    defp card(ctx) do
      MishkaAutomation.Wait
      |> Ash.Query.filter(run_id == ^ctx.run.id and kind == :decision)
      |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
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

  test "the trail over the title goes back to the run's workflow", ctx do
    run = run!(ctx)
    {:ok, view, _html} = live(ctx.conn, @root <> run.id)
    path = MishkaAutomationWeb.Routes.workflow_path(run.workflow_id)

    refute has_element?(view, "[data-testid=run-back]")

    view |> element("[data-testid=page-trail] a[href='#{path}']") |> render_click()
    assert_redirect(view, path)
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
