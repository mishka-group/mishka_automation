# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.AIAgentPagesTest do
  @moduledoc """
  What the pages say of an agent that asked a person before it used a tool (#266): the real engine
  runs it against a stand-in provider. While its card is open, One run, the builder and the step's
  Logs say it waits for a person, not for its time; once the person approved and it went on, it is
  one attempt with no retry; and One workflow lists the tools its model may use.
  """
  # The step types, the hub's test tools and the stand-in's provider are plugins on global events;
  # serve_localhost!/1 caches the master site for the node.
  use MishkaAutomation.ConnCase, async: false

  import ExUnit.CaptureLog, only: [with_log: 1]
  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.{AgentTurn, Run, RunEvent, Usage, Wait}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.AI
  alias MishkaAutomation.Test.Hooks.{HubLedgerActions, HubOperations}
  alias MishkaAutomation.Test.HubLedger.Entry
  alias MishkaAutomation.Tools
  alias MishkaAutomationWeb.Builder.Live
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Agent.{Actions, Operation}
  alias MishkaCmsCore.Install.Extensions

  @runs "/admin/dashboard/automation/runs"
  @workflows "/admin/dashboard/automation/workflows"
  @read "hub_test:project:read"

  setup :serve_localhost!
  setup :automation_site

  setup ctx do
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    {:ok, _policy} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@read), :ask)
    stand_in = AI.stand_in!()

    AI.provider!(stand_in,
      actor: ctx.admin,
      tenant: ctx.site.id,
      models: ["agent-model"],
      prices: %{"agent-model" => {3, 15}},
      fallback: false
    )

    master = create_user_with_permissions!(["admin:dashboard:*"])
    :ok = AdminSite.keep(master, ctx.site.id)
    AI.expect_call(stand_in, {:tool_calls, [{"hub_test-project-read", %{}}]})

    AI.expect_call(
      stand_in,
      {:text, "No project yet.", usage: %{in: 316, out: 40, cache_read: 1_536}}
    )

    workflow = workflow!(ctx)
    run = start_run!(%{workflow_id: workflow.id, input: %{}}, opts(ctx))
    drain()
    %{workflow: workflow, run: reload(ctx, run), people: [ctx.admin, master], stand_in: stand_in}
  end

  defp workflow!(ctx, settings \\ %{}, after_it \\ []) do
    agent = %{
      "id" => "agent",
      "group" => "agent",
      "type" => "ai.agent",
      "name" => "Agent",
      "settings" =>
        Map.merge(%{"prompt" => "Look.", "tools" => [@read], "max_tokens" => 128}, settings)
    }

    %{
      project_id: ctx.project.id,
      draft: %{
        "meta" => %{"name" => "Asks"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "agent", "name" => "agent"}],
        "steps" => [agent | after_it],
        "pipes" => []
      }
    }
    |> published_workflow!(opts(ctx))
    |> at_level!(4)
  end

  defp reload(ctx, run), do: Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false)

  defp approve!(ctx) do
    run_id = ctx.run.id

    Wait
    |> Ash.Query.filter(run_id == ^run_id and state == :open)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
    |> MishkaAutomation.answer_wait!(%{"answer" => "approved", "note" => "Checked."}, opts(ctx))

    drain()
    reload(ctx, ctx.run)
  end

  defp open(user, path) do
    {:ok, view, _html} = build_conn_for_host() |> log_in(user) |> live(path)
    render_async(view)
    view
  end

  defp texts(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(
      &(&1
        |> LazyHTML.text()
        |> unmarked()
        |> String.replace(~r/\s+/, " ")
        |> String.trim())
    )
  end

  defp text(view, selector), do: view |> texts(selector) |> Enum.join(" ")

  test "while its card is open it waits for a person, on every page", ctx do
    assert ctx.run.state == :waiting

    for user <- ctx.people do
      view = open(user, "#{@runs}/#{ctx.run.id}?step=agent")
      assert text(view, "[data-testid=run-lane-step-agent]") =~ "a person"
      refute text(view, "[data-testid=run-lane-step-agent]") =~ "its time"
      assert text(view, "[data-testid=run-step-result]") == "Waits for a person"
    end

    overlay = %{run: %{id: ctx.run.id}}
    message = %Phoenix.Socket.Broadcast{payload: %{data: ctx.run}}

    assert {:ok, %{run: %{waits_for: :person}}} =
             Live.overlay(message, overlay, %{actor: ctx.admin, id: ctx.workflow.id})
  end

  test "approved, it is one attempt that woke, with no retry", ctx do
    assert approve!(ctx).state == :succeeded

    for user <- ctx.people do
      view = open(user, "#{@runs}/#{ctx.run.id}?step=agent&tab=cost")
      assert text(view, "[data-testid=run-cost-tries]") == "Attempts 1 no retry"
      assert text(view, "[data-testid=run-cost-tools]") =~ "Tool calls 1 "
    end
  end

  test "the banner says a tool a person allowed, never as a step they approved", ctx do
    assert approve!(ctx).state == :succeeded

    for user <- ctx.people do
      banner = user |> open("#{@runs}/#{ctx.run.id}") |> text("[data-testid=run-finished-text]")
      assert banner =~ "A person let an agent use its tools once."
      refute banner =~ "approved"
      refute banner =~ "refused"
    end
  end

  test "a call a rule refused after a person allowed it is said so in the banner", ctx do
    {:ok, _rule} =
      MishkaAutomation.block_step("hub_test:project:read", "A person does it.", opts(ctx))

    assert approve!(ctx).state == :succeeded

    for user <- ctx.people do
      banner = user |> open("#{@runs}/#{ctx.run.id}") |> text("[data-testid=run-finished-text]")
      assert banner =~ "A person let an agent use its tools once."
      assert banner =~ "One of the calls they allowed was then refused, so it did not run."
    end
  end

  test "each card the agent waits on has its line in the journal, the level's gate too", ctx do
    AI.expect_call(ctx.stand_in, {:tool_calls, [{"hub_test-project-read", %{}}]})
    AI.expect_call(ctx.stand_in, {:tool_calls, [{"hub_test-project-read", %{}}]})
    AI.expect_call(ctx.stand_in, {:text, "Looked twice."})
    # The first run's two answers are still queued: it ends with them.
    assert approve!(ctx).state == :succeeded

    workflow = at_level!(workflow!(ctx), 1)
    run = start_run!(%{workflow_id: workflow.id, input: %{}}, opts(ctx))
    drain()

    ctx = %{ctx | run: run}
    for _card <- 1..3, do: approve!(ctx)
    assert reload(ctx, run).state == :succeeded

    waits =
      Wait
      |> Ash.Query.filter(run_id == ^run.id)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    assert Enum.frequencies_by(waits, & &1.purpose) == %{level_gate: 1, step: 2}

    lines =
      RunEvent
      |> Ash.Query.filter(run_id == ^run.id and kind == "wait_opened")
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    assert [_, _, _] = lines

    answers =
      RunEvent
      |> Ash.Query.filter(run_id == ^run.id and kind == "card_answered")
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    assert [_, _, _] = answers
    assert Enum.all?(answers, &(&1.message =~ "approved the card"))
    assert Enum.all?(answers, &(&1.meta["answered_by"] == ctx.admin.id))

    for user <- ctx.people do
      view = open(user, "#{@runs}/#{run.id}?step=agent")
      banner = text(view, "[data-testid=run-finished-text]")
      assert banner =~ "A person approved one step."
      assert banner =~ "A person let an agent use its tools 2 times."
      assert "Waited, went on below" in texts(view, "[data-testid=run-step-result]")
    end
  end

  test "a call a person approved that then failed says so on Turns, and why", ctx do
    assert approve!(ctx).state == :succeeded
    ledger = "hub_ledger:entry:read"
    :ok = plug_in(Actions.event(), HubLedgerActions)
    {:ok, _policy} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(ledger), :ask)

    Entry
    |> Ash.Changeset.for_create(:create, %{title: "Kept"}, tenant: ctx.site.id)
    |> Ash.create!(authorize?: false)

    wire = MishkaAutomation.AI.StepType.Agent.Tools.wire_name(ledger, %{})
    AI.expect_call(ctx.stand_in, {:tool_calls, [{wire, %{"fields" => ["title", "broken"]}}]})
    AI.expect_call(ctx.stand_in, {:text, "It did not work."})

    workflow = workflow!(ctx, %{"tools" => [ledger]})
    run = start_run!(%{workflow_id: workflow.id, input: %{}}, opts(ctx))
    drain()

    {done, _log} = with_log(fn -> approve!(%{ctx | run: run}) end)
    assert done.state == :succeeded

    why = "The tool failed with an error in its own code"

    for user <- ctx.people do
      view = open(user, "#{@runs}/#{run.id}?step=agent&tab=ai.turns")
      call = text(view, "[data-testid=run-turn-call]")
      assert call =~ "approved, but it failed"
      refute call =~ "ran, approved"
      assert text(view, "[data-testid=run-turn-call-why]") =~ why

      cost = open(user, "#{@runs}/#{run.id}?step=agent&tab=cost")
      assert text(cost, "[data-testid=run-cost-tools]") =~ "Tool calls 1 "
    end

    # A turn kept before its calls said so keeps the state "approved" beside the error.
    [turn | _later] =
      AgentTurn
      |> Ash.Query.filter(run_id == ^run.id)
      |> Ash.Query.sort(turn: :asc)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    before = for call <- turn.calls, do: %{call | "state" => "approved"}
    Ash.Seed.update!(turn, %{calls: before}, tenant: ctx.site.id)

    call =
      ctx.admin
      |> open("#{@runs}/#{run.id}?step=agent&tab=ai.turns")
      |> text("[data-testid=run-turn-call]")

    assert call =~ "approved, but it failed"
  end

  test "one that stopped at its cap never reads as a success, and the steps after it say why",
       ctx do
    assert approve!(ctx).state == :succeeded

    step = &%{"id" => &1, "group" => "agent", "type" => &2, "name" => &1, "settings" => &3}

    after_it = [
      step.("tidy", "script.lua", %{"code" => "return 1"}),
      step.("ask", "approval", %{"prompt" => "Go on?", "answered_by" => ["role:admin"]})
    ]

    limit = ~s("Agent" ended with "capped". The agent stopped at its cap on rounds.)
    not_run = "No path follows that, so the 2 steps after it did not run."

    for {steps, said} <- [{after_it, "#{limit} #{not_run}"}, {[], limit}] do
      AI.expect_call(ctx.stand_in, {:tool_calls, [{"hub_test-project-read", %{}}]})
      workflow = workflow!(ctx, %{"rounds" => 1}, steps)
      run = start_run!(%{workflow_id: workflow.id, input: %{}}, opts(ctx))
      drain()
      assert %{state: :succeeded, current_step_id: "agent"} = approve!(%{ctx | run: run})

      for user <- ctx.people do
        view = open(user, "#{@runs}/#{run.id}")
        assert text(view, "[data-testid=run-panel-title]") =~ "Finished with a warning"
        assert text(view, "[data-testid=run-state]") == "Finished with a warning"
        assert text(view, "[data-testid=run-ended-on]") == said
        refute has_element?(view, "[data-testid=run-made]")

        for %{"id" => id} <- steps do
          lane = text(view, "[data-testid=run-lane-step-#{id}]")
          assert lane =~ ~s("capped" led nowhere)
          refute lane =~ "condition"
        end

        runs = open(user, @runs)
        render_async(runs)
        row = text(runs, "[data-testid=run-row]:has([href*='#{run.id}'])")
        assert row =~ "Finished with a warning"
        assert row =~ ~s(ended at "Agent")
      end
    end
  end

  test "a read whose answer lacks its fields ends with a warning that names them", ctx do
    assert approve!(ctx).state == :succeeded
    fields = for name <- ~w(name city), do: %{"name" => name, "kind" => "text", "needed" => true}
    for _call <- 1..2, do: AI.expect_call(ctx.stand_in, {:object, %{"name" => "", "city" => ""}})

    draft = %{
      "meta" => %{"name" => "Read a mail"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "read", "name" => "Read"}],
      "steps" => [
        %{
          "id" => "read",
          "group" => "read",
          "type" => "ai.extract",
          "name" => "Read the order",
          "settings" => %{"prompt" => "{{input.mail}}", "fields" => fields}
        }
      ]
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))
      |> at_level!(4)

    run = start_run!(%{workflow_id: workflow.id, input: %{"mail" => "Hello."}}, opts(ctx))
    drain()

    for user <- ctx.people do
      view = open(user, "#{@runs}/#{run.id}")
      assert text(view, "[data-testid=run-panel-title]") =~ "Finished with a warning"

      assert text(view, "[data-testid=run-ended-on]") ==
               ~s("Read the order" ended with "invalid". ) <>
                 "The model's answer did not fit: name is needed. city is needed."
    end
  end

  test "the log tells each turn when its model answered, between the cards it asked", ctx do
    assert approve!(ctx).state == :succeeded

    kinds =
      RunEvent
      |> Ash.Query.filter(run_id == ^ctx.run.id)
      |> Ash.Query.sort(seq: :asc)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)
      |> Enum.map(& &1.kind)
      |> Enum.filter(&(&1 in ["model_call", "wait_opened", "card_answered", "step_done"]))

    assert Enum.take(kinds, 3) == ["model_call", "wait_opened", "card_answered"]
    assert kinds |> Enum.reverse() |> Enum.take(2) == ["step_done", "model_call"]
  end

  test "the Log and the journal keep the lines before the wait, live and on a reload", ctx do
    path = "#{@runs}/#{ctx.run.id}?step=agent&tab=log"
    before = open(ctx.admin, path)
    assert [_first] = answered(before, "run-log-line")

    assert approve!(ctx).state == :succeeded
    heard(before)

    for view <- [before | Enum.map(ctx.people, &open(&1, path))] do
      assert [_first, _second] = answered(view, "run-log-line")
      assert [_first, _second] = answered(view, "run-journal-line")

      lines = texts(view, "[data-testid=run-log-line]")
      at = &Enum.find_index(lines, fn line -> line =~ &1 end)
      assert at.("answered: ") < at.("approved the card")
      assert at.("approved the card") < length(lines) - 1
      assert lines == Enum.uniq(lines)
    end
  end

  test "the builder's run panel keeps the lines before the wait, live and on a reload", ctx do
    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    panel = fn user ->
      view = open(user, Routes.builder_path(ctx.workflow.id, step: "agent"))
      view |> element("[data-testid=run-log-expand]") |> render_click()
      view |> element("#automation-run-panel-tab-log") |> render_click()
      render_async(view)
      view
    end

    before = panel.(ctx.admin)
    assert [_first] = answered(before, "run-panel-log-line")

    assert approve!(ctx).state == :succeeded
    heard(before)

    for view <- [before | Enum.map(ctx.people, panel)] do
      assert [_first, _second] = answered(view, "run-panel-log-line")

      lines = texts(view, "[data-testid=run-panel-log-line]")
      at = &Enum.find_index(lines, fn line -> line =~ &1 end)
      assert at.("answered: ") < at.("approved the card")
      assert at.("approved the card") < length(lines) - 1
      assert lines == Enum.uniq(lines)
    end
  end

  defp answered(view, part),
    do: view |> texts("[data-testid=#{part}]") |> Enum.filter(&(&1 =~ "agent-model answered: "))

  # The first render ends once the page heard every change, the second once it read them.
  defp heard(view) do
    _heard = render(view)
    render_async(view)
  end

  test "each answer of a read that asked twice keeps its own time", ctx do
    assert approve!(ctx).state == :succeeded
    fields = [%{"name" => "city", "kind" => "text", "needed" => true}]
    for city <- ["", "Dubai"], do: AI.expect_call(ctx.stand_in, {:object, %{"city" => city}})

    draft = %{
      "meta" => %{"name" => "Read a mail"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "read", "name" => "Read"}],
      "steps" => [
        %{
          "id" => "read",
          "group" => "read",
          "type" => "ai.extract",
          "name" => "Read the order",
          "settings" => %{"prompt" => "{{input.mail}}", "fields" => fields}
        }
      ],
      "pipes" => []
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))
      |> at_level!(4)

    run = start_run!(%{workflow_id: workflow.id, input: %{"mail" => "Hello."}}, opts(ctx))
    drain()
    assert reload(ctx, run).state == :succeeded

    all = fn resource, sort ->
      resource
      |> Ash.Query.filter(run_id == ^run.id)
      |> Ash.Query.sort(sort)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    end

    assert [first, second] = Enum.filter(all.(RunEvent, :seq), &(&1.kind == "model_call"))
    assert [_first, asked_again] = all.(Usage, :inserted_at)

    # The first answer came before the second call was even counted.
    assert DateTime.before?(first.at, asked_again.inserted_at)
    assert DateTime.before?(first.at, second.at)
  end

  test "a turn says the same tokens on the Turns tab, the Cost tab and the Log", ctx do
    assert approve!(ctx).state == :succeeded
    page = "#{@runs}/#{ctx.run.id}?step=agent"
    turns = ctx.admin |> open(page <> "&tab=ai.turns") |> texts("[data-testid=run-turn-spent]")
    assert "1,852 in · 40 out · cache 83%" <> _cost = List.last(turns)

    calls = open(ctx.admin, page <> "&tab=cost")

    assert calls |> texts("[data-testid=run-call]") |> List.last() =~
             "1,852 in · 40 out · cache 83%"

    assert ctx.admin |> open(page <> "&tab=log") |> render() |> unmarked() =~
             "agent-model answered: 1,852 tokens in (1,536 from the cache), 40 out, $"

    assert %{"tokens_in" => tokens_in, "cache_read" => 1_536} =
             reload(ctx, ctx.run).data["steps"]["agent"]["output"]["usage"]

    assert tokens_in >= 316
  end

  test "One workflow lists the tools its agent may use, each with its page", ctx do
    for user <- ctx.people do
      view = open(user, "#{@workflows}/#{ctx.workflow.id}")
      assert texts(view, "[data-testid=uses-tools] [data-testid=uses-chip]") == ["Read a project"]
      refute text(view, "[data-testid=uses-tools]") =~ "None"
      assert has_element?(view, "[data-testid=uses-tools] a[href*='tools']")
    end
  end
end
