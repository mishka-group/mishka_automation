# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.RunPageGroupCardsTest do
  @moduledoc """
  One run's page (#57) of a run whose "together" group asked three people: the finished panel
  counts what its people did in every branch, the lane's pill of each approval step says its own
  answer in the answer's tone (never "Done") with its time under it (not its group's branch
  count), and "What each step did" lists each step of the group with the same words and tone. A
  group that got too few approvals says how many were approved, needed and refused. A group with
  branches that ended on an outcome nothing follows says which, or how many items and the first few.
  """

  # serve_localhost!/1 caches the master site for the node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import MishkaCmsCore.Test.Text

  alias MishkaAutomationWeb.{Run, Workflow}

  @root "/admin/dashboard/automation/runs/"

  setup :serve_localhost!

  setup :automation_site

  setup %{site: site, admin: admin}, do: %{opts: [actor: admin, tenant: site.id]}

  defp ask(index),
    do: %{
      "id" => "a#{index}",
      "group" => "start",
      "type" => "approval",
      "name" => "Approve as team #{index}",
      "settings" => %{"prompt" => "Team #{index}: go on?", "answered_by" => ["role:admin"]}
    }

  defp run!(ctx) do
    draft = %{
      "meta" => %{"name" => "Three teams"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [
        %{
          "key" => "start",
          "name" => "Start",
          "mode" => "together",
          "rules" => %{"join" => "approvals", "count" => 2}
        }
      ],
      "steps" => Enum.map(1..3, &ask/1),
      "pipes" => []
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, ctx.opts)
    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
    drain()
    run
  end

  defp cards(ctx, run) do
    ctx.opts
    |> MishkaAutomation.list_waits!()
    |> Enum.filter(&(&1.run_id == run.id and &1.kind == :decision))
    |> Map.new(&{&1.step_id, &1})
  end

  defp answer!(ctx, card, answer) do
    MishkaAutomation.answer_wait!(card, %{"answer" => answer, "note" => "Checked."}, ctx.opts)
    drain()
  end

  defp expire!(ctx, card) do
    card
    |> Ash.Changeset.for_update(:expire, %{},
      tenant: ctx.site.id,
      context: %{private: %{ash_oban?: true}},
      authorize?: false
    )
    |> Ash.update!()

    drain()
  end

  defp text(view, selector), do: view |> element(selector) |> render()

  defp step_row?(view, index, word),
    do:
      has_element?(
        view,
        "[data-testid=run-step-row]",
        ~r/Approve as team #{index}[\s\S]*#{word}/
      )

  defp lane_pill(view, id) do
    pill = element(view, "[data-testid=run-lane-step-#{id}] [data-tone]")
    html = render(pill)
    [tone] = html |> LazyHTML.from_fragment() |> LazyHTML.attribute("data-tone")
    {html |> LazyHTML.from_fragment() |> LazyHTML.text() |> String.trim(), tone}
  end

  defp result_tone(view, word) do
    [tone] =
      view
      |> render()
      |> LazyHTML.from_document()
      |> LazyHTML.query("[data-testid=run-step-result]")
      |> Enum.filter(&(LazyHTML.text(&1) =~ word))
      |> Enum.flat_map(&LazyHTML.attribute(&1, "data-tone"))
      |> Enum.uniq()

    tone
  end

  test "a card nobody answered and two approvals: each step says its own answer", ctx do
    run = run!(ctx)
    %{"a1" => one, "a2" => two, "a3" => three} = cards(ctx, run)

    expire!(ctx, one)
    answer!(ctx, two, "approved")
    answer!(ctx, three, "approved")

    {:ok, view, _html} = live(ctx.conn, @root <> run.id)

    finished = text(view, "[data-testid=run-finished-text]")
    assert finished =~ "There were 2 approvals."
    assert finished =~ "One card ended with no answer."
    refute finished =~ "approved one step"

    assert lane_pill(view, "a1") == {"Ended, no answer", "mute"}
    assert lane_pill(view, "a2") == {"Approved", "ok"}
    assert lane_pill(view, "a3") == {"Approved", "ok"}

    for id <- ["a1", "a2", "a3"] do
      refute text(view, "[data-testid=run-lane-step-#{id}]") =~ "Done"
      meta = text(view, "[data-testid=run-lane-meta-#{id}]")
      refute meta =~ "branches"
      refute meta =~ "Approved"
    end

    for {index, word} <- [{1, "Ended, no answer"}, {2, "Approved"}, {3, "Approved"}] do
      assert step_row?(view, index, word)
    end
  end

  test "a rejected card in the group reads Rejected in the lane and the steps", ctx do
    run = run!(ctx)
    %{"a1" => one, "a2" => two, "a3" => three} = cards(ctx, run)

    answer!(ctx, one, "rejected")
    answer!(ctx, two, "approved")
    answer!(ctx, three, "approved")

    {:ok, view, _html} = live(ctx.conn, @root <> run.id)

    assert lane_pill(view, "a1") == {"Rejected", "bad"}
    assert step_row?(view, 1, "Rejected")

    {:ok, shown} = Run.Page.read(run.id, ctx.admin)

    assert %{"a1" => :stopped, "a2" => :done, "a3" => :done} =
             Map.new(Run.Page.lane(shown), &{&1.id, &1.state})

    {:ok, workflow} = Workflow.Page.read(run.workflow_id, ctx.admin)

    assert %{state: :stopped, ended: "Rejected"} =
             workflow |> Workflow.Page.lane() |> Enum.find(&(&1.id == "a1"))

    assert result_tone(view, "Rejected") == "bad"
    assert result_tone(view, "Approved") == "ok"

    finished = text(view, "[data-testid=run-finished-text]")
    assert finished =~ "There were 2 approvals."
    assert finished =~ "One step was rejected."
  end

  test "too few approvals: each step's pill says its own end, and the failure counts them plainly",
       ctx do
    run = run!(ctx)
    %{"a1" => one, "a2" => two, "a3" => three} = cards(ctx, run)

    expire!(ctx, one)
    answer!(ctx, two, "approved")
    answer!(ctx, three, "rejected")

    {:ok, view, _html} = live(ctx.conn, @root <> run.id)

    assert lane_pill(view, "a1") == {"Ended, no answer", "mute"}
    assert lane_pill(view, "a2") == {"Approved", "ok"}
    assert lane_pill(view, "a3") == {"Rejected", "bad"}
    assert result_tone(view, "Ended, no answer") == "mute"

    sentence = "Too few were approved: 1 of 3 approved, 2 needed (2 refused)"
    html = render(view)
    assert html =~ sentence
    refute html =~ "were refused"

    assert has_element?(
             view,
             "[data-testid=run-journal-line]",
             sentence <> ". The run stopped."
           )
  end

  describe "branches that ended on an outcome nothing follows (#266)" do
    setup ctx do
      :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.LookSteps)
      MishkaAutomation.Test.Work.reset()
      master = create_user_with_permissions!(["*"])
      :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, ctx.site.id)
      %{people: [ctx.admin, master]}
    end

    defp looked!(ctx, group, steps, input) do
      draft = %{
        "meta" => %{"name" => "Looks"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [Map.put(group, "key", "looks")],
        "steps" => for({id, type} <- steps, do: look(id, type)),
        "pipes" => []
      }

      workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, ctx.opts)
      run = start_run!(%{workflow_id: workflow.id, input: input}, ctx.opts)
      drain()
      run
    end

    defp look(id, type),
      do: %{"id" => id, "group" => "looks", "type" => type, "name" => String.capitalize(id)}

    defp words_of(view, selector),
      do: view |> text(selector) |> LazyHTML.from_fragment() |> LazyHTML.text() |> unmarked()

    defp seen(ctx, run) do
      for user <- ctx.people do
        {:ok, view, _html} = build_conn_for_host() |> log_in(user) |> live(@root <> run.id)
        assert words_of(view, "[data-testid=run-panel-title]") =~ "Finished with a warning"
        assert has_element?(view, "[data-testid=run-journal-line]", "Run finished with a warning")
        view
      end
    end

    test "a loop over 200 items says a count and the first three, never a line for each", ctx do
      items = for n <- 1..200, do: %{"outcome" => if(rem(n, 10) == 3, do: "capped", else: "ok")}
      group = %{"name" => "Mails", "mode" => "for_each", "rules" => %{"items" => "input.items"}}
      # Both harmless to repeat: a step with an effect outside runs as a Durable execution, 38
      # statements an item more for nothing this page shows.
      steps = [{"look", "test.look"}, {"save", "test.look"}]
      run = looked!(ctx, group, steps, %{"items" => items})

      for view <- seen(ctx, run) do
        assert view |> words_of("[data-testid=run-ended-on]") |> String.trim() ==
                 ~s(In "Mails", 20 of 200 items ended with a warning: item 3 at "Look" with ) <>
                   ~s("capped", item 13 at "Look" with "capped", item 23 at "Look" with "capped", ) <>
                   "and 17 more."

        for {id, _type} <- steps,
            do:
              assert(
                words_of(view, "[data-testid=run-lane-meta-#{id}]") =~
                  "20 of 200 items with a warning"
              )
      end
    end

    test "a step that ended with no tools never reads as done, nor by its outcome's code", ctx do
      input = %{"outcomes" => %{"look" => "no_tools"}}
      run = looked!(ctx, %{"name" => "One"}, [{"look", "test.look"}], input)

      for view <- seen(ctx, run) do
        assert view |> words_of("[data-testid=run-ended-on]") |> String.trim() ==
                 ~s("Look" ended with "no tools".)

        assert {word, "warn"} = lane_pill(view, "look")
        assert unmarked(word) == "Ended: no tools"
        assert result_tone(view, word) == "warn"
        refute render(view) =~ "Handed on its result"
        refute words_of(view, "[data-testid=run-steps]") =~ "no_tools"
      end
    end

    test "a step that ended with no tools says so in the log, the journal and the workflow's lane",
         ctx do
      input = %{"outcomes" => %{"look" => "no_tools"}}
      run = looked!(ctx, %{"name" => "One"}, [{"look", "test.look"}], input)

      for view <- seen(ctx, run) do
        assert words_of(view, "[data-testid=run-journal]") =~ "Look: ended: no tools"

        render_patch(view, @root <> run.id <> "?tab=log")
        assert words_of(view, "[data-testid=run-log]") =~ "Look: ended: no tools"
        refute render(view) =~ "Look: done"
        refute has_element?(view, "[data-testid=run-log-line] .bg-\\[\\#1f9d6b\\]")
      end

      for user <- ctx.people do
        conn = log_in(build_conn_for_host(), user)
        {:ok, view, _html} = live(conn, MishkaAutomationWeb.Routes.workflow_path(run.workflow_id))
        render_async(view)

        assert words_of(view, "[data-testid=lane-step-look]") =~ "Ended: no tools"
        assert has_element?(view, "[data-testid=lane-step-look][data-state=warned]")

        view |> element("[data-testid=lane-step-look]") |> render_click()
        assert words_of(view, "[data-testid=step-drawer-state]") =~ "Ended: no tools"
        assert view |> words_of("[data-testid=step-drawer-well]") |> String.trim() == "0%"
        assert words_of(view, "[data-testid=activity-well]") =~ "0%"
      end
    end

    test "a step that ended with no tools is a warning in the Control room's trace", ctx do
      input = %{"outcomes" => %{"look" => "no_tools"}}
      steps = [{"look", "test.look"}, {"save", "test.work"}]
      run = looked!(ctx, %{"name" => "One"}, steps, input)

      for user <- ctx.people do
        path = MishkaAutomationWeb.Routes.control_path(trace: run.id)
        {:ok, view, _html} = build_conn_for_host() |> log_in(user) |> live(path)
        render_async(view)

        look = "[data-testid=control-trace] [data-testid=control-span]"
        assert has_element?(view, look <> "[data-state=warned]", words("1. Look"))
        assert has_element?(view, look <> "[data-state=skip]", words("2. Save"))
        assert words_of(view, "[data-testid=control-trace]") =~ "Ended: no tools"
      end
    end

    test "a together group names each branch, on its own step too", ctx do
      group = %{"name" => "Checks", "mode" => "together"}
      steps = for id <- ~w(one two three), do: {id, "test.look"}
      outcomes = %{"one" => "capped", "three" => "capped", "two" => "empty"}
      run = looked!(ctx, group, steps, %{"outcomes" => outcomes})

      for view <- seen(ctx, run) do
        assert view |> words_of("[data-testid=run-ended-on]") |> String.trim() ==
                 ~s(In "Checks", "One" ended with "capped", "Three" ended with "capped".)

        for id <- ~w(one three),
            do:
              assert(
                words_of(view, "[data-testid=run-lane-meta-#{id}]") =~ ~s(ended with "capped")
              )

        refute words_of(view, "[data-testid=run-lane-meta-two]") =~ "ended with"
      end
    end
  end

  # A step, a person's approval of it, then a last line written at `level`.
  defp asked_once!(ctx, level) do
    step = &%{"id" => &1, "group" => "start", "type" => &2, "name" => &3, "settings" => &4}

    draft = %{
      "meta" => %{"name" => "One team"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "start", "name" => "Start"}],
      "steps" => [
        step.("write", "flow.log", "Write", %{"level" => "info", "message" => "Written"}),
        step.("a1", "approval", "Approve", ask(1)["settings"]),
        step.("say", "flow.log", "Say", %{"level" => level, "message" => "One link was left out"})
      ]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, ctx.opts)
    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
    drain()
    run
  end

  defp open_card(ctx, run) do
    ctx.opts
    |> MishkaAutomation.list_waits!()
    |> Enum.find(&(&1.run_id == run.id and &1.state == :open))
  end

  test "a group that went through no item says so on each of its steps", ctx do
    line = %{"id" => "say", "group" => "rows", "type" => "flow.log", "name" => "Say"}
    each = %{"key" => "rows", "name" => "Rows", "mode" => "for_each"}

    # The start group is empty and no pipe leaves it, so a run begins in the group.
    draft = %{
      "meta" => %{"name" => "Clean rows"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [
        %{"key" => "start", "name" => "Start"},
        Map.put(each, "rules", %{"items" => "input.rows"})
      ],
      "steps" => [Map.put(line, "settings", %{"level" => "info", "message" => "{{item}}"})]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, ctx.opts)

    for {input, short, whole} <- [
          {%{"rows" => []}, "the list was empty", "The list was empty, so nothing was done."},
          {%{"input" => "[1]"}, "input.rows was not there",
           "The run held nothing at input.rows, so there was no list to go through and nothing was done."}
        ] do
      run = start_run!(%{workflow_id: workflow.id, input: input}, ctx.opts)
      drain()

      for step <- ["rows__each", "say", "rows__join"] do
        {:ok, view, _html} = live(ctx.conn, @root <> run.id <> "?step=" <> step)
        assert words_of(view, "[data-testid=run-log-none]") =~ whole
        assert words_of(view, "[data-testid=run-lane-step-#{step}]") =~ short
      end

      {:ok, view, _html} = live(ctx.conn, @root <> run.id)
      assert words_of(view, "[data-testid=run-made]") =~ whole
      refute words_of(view, "[data-testid=run-made]") =~ "handed on its result"

      {:ok, view, _html} =
        live(ctx.conn, MishkaAutomationWeb.Routes.workflow_path(workflow.id, "overview"))

      render_async(view)
      assert words_of(view, "[data-testid=workflow-lane]") =~ "Skipped, " <> short
      refute words_of(view, "[data-testid=workflow-lane]") =~ "Not reached"
    end
  end

  test "a step not reached says why: its condition was not met, or the run went another way",
       ctx do
    line = fn id, group ->
      settings = %{"level" => "info", "message" => id}
      %{"id" => id, "group" => group, "type" => "flow.log", "name" => id, "settings" => settings}
    end

    condition = %{"value" => "input.topic", "is" => "eq", "compared_with" => "x"}

    draft = %{
      "meta" => %{"name" => "Ways"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => for(key <- ~w(first failed chosen), do: %{"key" => key, "name" => key}),
      "steps" => [line.("write", "first"), line.("tell", "failed"), line.("send", "chosen")],
      "pipes" => [
        %{"from" => "first", "to" => "failed", "kind" => "failure", "on" => "error"},
        %{"from" => "first", "to" => "chosen", "condition" => condition}
      ]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, ctx.opts)
    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
    drain()
    {:ok, view, _html} = live(ctx.conn, @root <> run.id)

    assert text(view, "[data-testid=run-lane-step-send]") =~ "its condition was not met"

    assert unmarked(text(view, "[data-testid=run-lane-step-tell]")) =~
             "not on this run&#39;s path"

    assert has_element?(view, "[data-testid=run-state]", "Finished well")

    # The record of each says it whole, and that it cost nothing.
    for {step, why} <- [
          {"send", ~s(Skipped. The condition input.topic == "x" was false.)},
          {"tell", "Skipped. The run went another way."}
        ] do
      {:ok, view, _html} = live(ctx.conn, @root <> run.id <> "?step=" <> step)
      said = words_of(view, "[data-testid=run-log-none]")
      assert said =~ why
      assert said =~ "The step did not run and cost nothing."
    end
  end

  test "the way not taken names the condition that held", ctx do
    line = fn id ->
      settings = %{"level" => "info", "message" => id}
      %{"id" => id, "group" => id, "type" => "flow.log", "name" => id, "settings" => settings}
    end

    condition = %{"value" => "input.topic", "is" => "not_empty"}

    draft = %{
      "meta" => %{"name" => "Two ways"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => for(key <- ~w(write send other), do: %{"key" => key, "name" => key}),
      "steps" => Enum.map(~w(write send other), line),
      "pipes" => [
        %{"from" => "write", "to" => "send", "condition" => condition},
        %{"from" => "write", "to" => "other"}
      ]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, ctx.opts)
    run = start_run!(%{workflow_id: workflow.id, input: %{"topic" => "x"}}, ctx.opts)
    drain()

    {:ok, view, _html} = live(ctx.conn, @root <> run.id <> "?step=other")
    assert words_of(view, "[data-testid=run-lane-step-other]") =~ "the run went to \"send\""

    assert words_of(view, "[data-testid=run-log-none]") =~
             "The condition input.topic is not empty was true, so the run went another way."
  end

  test "one step sent back twice counts its rounds, not two steps", ctx do
    run = asked_once!(ctx, "info")
    changes = %{"answer" => "changes", "back_to" => "write", "note" => "Plainer."}

    for _round <- 1..2 do
      ctx |> open_card(run) |> MishkaAutomation.answer_wait!(changes, ctx.opts)
      drain()
    end

    answer!(ctx, open_card(ctx, run), "approved")
    {:ok, view, _html} = live(ctx.conn, @root <> run.id)

    finished = text(view, "[data-testid=run-finished-text]")
    assert unmarked(finished) =~ "A person approved one step."
    assert unmarked(finished) =~ "The run was sent back for changes 2 times."
    refute unmarked(finished) =~ "steps were"
  end

  describe "a step whose person asked for changes" do
    # Two people in a row, so round 2 waits at the first while the second is not asked yet.
    defp asked_twice!(ctx, pipes \\ []) do
      step =
        &%{
          "id" => &1,
          "group" => &2,
          "type" => "approval",
          "name" => &3,
          "settings" => ask(1)["settings"]
        }

      write = %{
        "id" => "write",
        "group" => "start",
        "type" => "flow.log",
        "name" => "Write",
        "settings" => %{"level" => "info", "message" => "Written"}
      }

      draft = %{
        "meta" => %{"name" => "Two people"},
        "triggers" => [%{"type" => "manual"}],
        "groups" =>
          for(key <- ["start" | Enum.map(pipes, & &1["to"])], do: %{"key" => key, "name" => key}),
        "steps" =>
          [
            write,
            step.("plan", "start", "Agree the plan"),
            step.("text", "start", "Agree the text")
          ] ++
            for(%{"to" => key} <- pipes, do: step.("other", key, "Ask the other team")),
        "pipes" => pipes
      }

      workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, ctx.opts)
      run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
      drain()
      answer!(ctx, open_card(ctx, run), "approved")

      ctx
      |> open_card(run)
      |> MishkaAutomation.answer_wait!(
        %{"answer" => "changes", "back_to" => "write", "note" => "Plainer."},
        ctx.opts
      )

      drain()
      run
    end

    # The step in the run's lane, in the workflow's, and its dot on the builder's canvas.
    defp stands(ctx, run) do
      {:ok, run_page, _html} = live(ctx.conn, @root <> run.id)
      path = MishkaAutomationWeb.Routes.workflow_path(run.workflow_id)
      {:ok, workflow_page, _html} = live(ctx.conn, path)
      state = &(&1 |> LazyHTML.from_fragment() |> LazyHTML.attribute("data-state") |> hd())
      ran = text(run_page, "[data-testid=run-lane-step-text]")
      drawn = text(workflow_page, "[data-testid=lane-step-text]")

      {:ok, %{steps: dots}} =
        MishkaAutomationWeb.Builder.Live.overlay(:opened, %{}, %{
          id: run.workflow_id,
          actor: ctx.admin
        })

      %{run: {state.(ran), ran}, workflow: {state.(drawn), drawn}, builder: dots["text"]}
    end

    test "waits for a person again while round 2 is on its way to it, and once it asks", ctx do
      run = asked_twice!(ctx)

      assert %{run: {"wait", in_run}, workflow: {"wait", in_workflow}, builder: :waiting} =
               stands(ctx, run)

      assert in_run =~ "Changes asked"
      assert in_run =~ "asks again"
      assert in_workflow =~ "Waits for a person again, once the changes are made"

      answer!(ctx, open_card(ctx, run), "approved")

      assert %{run: {"wait", _asked}, workflow: {"wait", in_workflow}, builder: :waiting} =
               stands(ctx, run)

      assert in_workflow =~ "Waits for a person"
      refute in_workflow =~ "again"

      answer!(ctx, open_card(ctx, run), "approved")

      assert %{run: {"done", in_run}, workflow: {"done", _drawn}, builder: :done} =
               stands(ctx, run)

      assert in_run =~ "Approved"
    end

    test "is not asked again when a pipe of its own leads the changes on", ctx do
      run = asked_twice!(ctx, [%{"from" => "start", "to" => "more", "on" => "changes"}])

      assert %{run: {"stopped", in_run}, workflow: {"stopped", in_workflow}} = stands(ctx, run)

      for drawn <- [in_run, in_workflow] do
        assert drawn =~ "Changes asked"
        refute drawn =~ "again"
      end
    end

    test "is not asked again once the run was stopped", ctx do
      run = asked_twice!(ctx)
      MishkaAutomation.cancel_run!(run, %{}, ctx.opts)

      assert %{run: {"stopped", in_run}, workflow: {"stopped", in_workflow}} = stands(ctx, run)
      for drawn <- [in_run, in_workflow], do: assert(drawn =~ "Changes asked")
    end
  end

  test "a run that asked a person and ended on a warning says Finished with a warning everywhere",
       ctx do
    run = asked_once!(ctx, "warn")
    answer!(ctx, open_card(ctx, run), "approved")
    pill = "[data-testid=run-state]"
    warned = "Finished with a warning"

    {:ok, view, _html} = live(ctx.conn, @root <> run.id)
    assert text(view, "[data-testid=run-panel-title]") =~ warned
    assert has_element?(view, pill, warned)

    {:ok, runs, _html} = live(ctx.conn, String.trim_trailing(@root, "/"))
    render_async(runs)
    render_async(runs)
    assert has_element?(runs, "[data-testid=run-row] " <> pill, warned)

    path = MishkaAutomationWeb.Routes.workflow_path(run.workflow_id)
    {:ok, workflow, _html} = live(ctx.conn, path)
    render_async(workflow)
    assert has_element?(workflow, "[data-testid=latest-run] " <> pill, warned)

    quiet = asked_once!(ctx, "info")
    answer!(ctx, open_card(ctx, quiet), "approved")
    {:ok, view, _html} = live(ctx.conn, @root <> quiet.id)
    assert has_element?(view, pill, "Finished, asked a person")
  end
end
