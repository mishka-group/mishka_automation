# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Step.SessionTest do
  @moduledoc """
  The step Coding agent (#40) in whole runs, its agent a stand-in that calls the hub's tools: what
  goes in and comes out, an answer that does not fit, nobody there, a stop on either side, a loop, a
  For each, and who may take the work.
  """
  # Step types are plugged in on a global event, and the hub counts its calls on a table of the node.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.StandInAgent
  import Req.Test, only: [set_req_test_to_shared: 1]
  import MishkaCmsCore.Localized, only: [unmark: 1]

  require Ash.Query

  alias MishkaAutomation.Coding
  alias MishkaAutomation.Coding.Step.{Job, Session}
  alias MishkaAutomation.{CodingTask, StepType, Usage, Wait}
  alias MishkaAutomation.Engine.Data
  alias MishkaAutomation.Guard.Words
  alias MishkaAutomation.Settings.Installed
  alias MishkaAutomation.Test.Work
  alias MishkaAutomationWeb.Routes

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)
    Work.reset()
  end

  # The engine's job asks what a test stubs.
  setup :set_req_test_to_shared
  setup :automation_site

  setup ctx, do: agent!(ctx, at_once: 5, owner_id: ctx.admin.id)

  @main [%{"key" => "main", "name" => "Main"}]

  defp ask(settings \\ %{}, group \\ "main") do
    %{
      "id" => "ask",
      "type" => "agent.session",
      "name" => "Ask",
      "group" => group,
      "settings" => Map.merge(%{"task" => "Name the best city"}, settings)
    }
  end

  defp after_it(group \\ "main"),
    do: %{"id" => "after", "type" => "test.work", "name" => "After", "group" => group}

  defp start!(ctx, steps, input \\ %{}, attrs \\ %{}, run \\ %{}) do
    draft =
      Map.merge(
        %{
          "meta" => %{"name" => "Cities"},
          "triggers" => [%{"type" => "manual"}],
          "groups" => @main,
          "steps" => steps
        },
        attrs
      )

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(Map.merge(%{workflow_id: workflow.id, input: input}, run), opts(ctx))
    drain()
    run
  end

  defp reload(ctx, run),
    do: MishkaAutomation.get_run!(run.id, [load: :ended_on] ++ opts(ctx))

  defp output(run), do: run.data["steps"]["ask"]["output"]

  defp tasks(ctx) do
    CodingTask
    |> Ash.Query.sort(id: :asc)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  defp open_waits(ctx) do
    Wait
    |> Ash.Query.filter(purpose == :outside and state == :open)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  # `hours` went by since the step asked, and its wait ends.
  defp time_is_up!(ctx, hours \\ 24) do
    for task <- tasks(ctx),
        do: Ash.Seed.update!(task, %{asked_at: DateTime.add(DateTime.utc_now(), -hours, :hour)})

    for wait <- open_waits(ctx) do
      wait
      |> Ash.Changeset.for_update(:expire, %{}, tenant: ctx.site.id, authorize?: false)
      |> Ash.update!()
    end

    drain()
  end

  @city %{"fields" => [%{"name" => "city"}, %{"name" => "total", "kind" => "number"}]}

  test "its agent gets the task and the values, and what it hands in goes on", ctx do
    settings =
      Map.merge(@city, %{
        "task" => "Which city sold most in {{input.month}}?\nWrite a report.",
        "input" => [
          %{"name" => "rows", "value" => "{{input.rows}}"},
          %{"name" => "note", "value" => "For {{input.month}}"}
        ]
      })

    rows = [%{"city" => "Dubai", "total" => 3, "api_key" => "s3cret"}]
    run = start!(ctx, [ask(settings), after_it()], %{"month" => "May", "rows" => rows})
    assert %{state: :waiting, current_step_id: "ask"} = reload(ctx, run)

    assert %{title: "Which city sold most in May?", repository: nil, source: "Cities"} =
             task = take!(ctx.agent)

    assert task.body =~ "Write a report."

    assert %{note: "For May", rows: [%{city: "Dubai", total: 3, api_key: "[hidden]"}]} =
             task.input

    assert ["city", "total"] = Enum.map(task.output_shape.fields, & &1.name)

    assert %{result: "done"} =
             hand_in!(ctx.agent, task.task_id, %{
               "answer" => "Dubai did.",
               "output" => %{"city" => "Dubai", "total" => 3},
               "files" => [%{"name" => "out/report.md", "text" => "# Dubai"}]
             })

    drain()
    run = reload(ctx, run)
    assert run.state == :succeeded

    assert %{
             "answer" => "Dubai did.",
             "output" => %{"city" => "Dubai", "total" => 3},
             "files" => [%{"name" => "out/report.md", "text" => "# Dubai"}],
             "rounds" => 0,
             "agent" => "claude_code"
           } = output(run)

    assert Enum.all?(Work.effects(), fn {_key, times} -> times == 1 end)

    path = Routes.coding_job_path(task.task_id)
    assert [%{"text" => made, "link" => ^path}] = output(run)["made"]
    assert unmarked(made) == "The coding task: Which city sold most in May?"

    admin = ctx.admin.id

    assert [%{kind: :agent, own_agent: true, person_id: ^admin, cost: cost}] =
             Ash.read!(Usage, tenant: ctx.site.id, authorize?: false)

    assert Decimal.eq?(cost, 0)

    # Its session is a line of the run, at its step: the trace's row and the log's (#79).
    assert [%{run_id: run_id, meta: meta} = line] = sessions(ctx)
    assert {line.kind, run_id, line.step_id} == {"agent_session", run.id, "ask"}
    assert {meta["task_id"], meta["agent"]} == {task.task_id, "Claude Code"}

    # Its agent told no numbers, so none stands there.
    assert unmarked(line.message) ==
             "Claude Code finished its session: it told no turns and no cost"

    assert {meta["turns"], meta["cost"]} == {nil, nil}
    refute inspect(line) =~ "s3cret"
  end

  defp sessions(ctx) do
    MishkaAutomation.RunEvent
    |> Ash.Query.filter(string_starts_with(kind, "agent_"))
    |> Ash.Query.load(:step_id)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  test "a piece that runs twice makes one task", ctx do
    draft = %{
      "meta" => %{"name" => "Once"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => @main,
      "steps" => [ask()]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    :ok = crash_after_step(run, ctx.admin)
    drain()

    assert [%{kind: :step, run_id: run_id}] = tasks(ctx)
    assert run_id == run.id
    assert [_one] = open_waits(ctx)
  end

  test "an agent done before the run wrote that it waits is heard a minute later", ctx do
    run = start!(ctx, [ask()])
    [task] = tasks(ctx)
    [wait] = open_waits(ctx)
    # As it was in that moment.
    wait = Ash.Seed.update!(wait, %{outside_key: "not yet"})
    hand_in!(ctx.agent, take!(ctx.agent).task_id)
    drain()
    assert reload(ctx, run).state == :waiting
    assert %{state: :done, given_at: nil} = done = hd(tasks(ctx))

    Ash.Seed.update!(wait, %{outside_key: task.id})
    AshOban.run_trigger(done, :tell_step)
    drain()
    assert reload(ctx, run).state == :succeeded
    assert %{given_at: %DateTime{}} = hd(tasks(ctx))
  end

  describe "an answer that does not fit" do
    test "goes back with what is wrong, and the right one goes on", ctx do
      run = start!(ctx, [ask(Map.put(@city, "rounds", 2)), after_it()])
      %{task_id: id} = take!(ctx.agent)

      done = %{"task_id" => id, "summary" => "Done"}
      assert refused(ctx.agent, "tasks.submit", done) =~ ~r/City .*Total .*Round 1 of 2/
      drain()
      assert reload(ctx, run).state == :waiting

      right = %{"output" => %{"city" => "Riyadh", "total" => "2.5"}}
      assert %{result: "done"} = hand_in!(ctx.agent, id, right)
      drain()

      run = reload(ctx, run)
      assert run.state == :succeeded
      assert %{"rounds" => 1, "output" => %{"total" => 2.5}} = output(run)
    end

    @tag :capture_log
    test "ends the step on its own outcome after the last round, with the reason", ctx do
      run = start!(ctx, [ask(Map.put(@city, "rounds", 0)), after_it()])
      %{task_id: id} = take!(ctx.agent)
      done = %{"task_id" => id, "summary" => "Done"}
      assert refused(ctx.agent, "tasks.submit", done) =~ "It was the last round"
      drain()

      run = reload(ctx, run)
      assert run.ended_on == "failed"
      assert unmarked(output(run)["why"]) =~ "did not fit"
      assert Work.effects() == %{}
      assert [%{state: :failed}] = tasks(ctx)
      assert refused(ctx.agent, "tasks.context", %{"task_id" => id}) =~ "over"
    end
  end

  describe "with a machine that is off" do
    defp machine!(ctx, changes) do
      ctx.machine
      |> Ash.reload!(tenant: ctx.site.id, authorize?: false)
      |> Ash.Changeset.for_update(:edit, changes, opts(ctx))
      |> Ash.update!()
    end

    test "outside its hours the step waits until it opens, says so, and goes on then", ctx do
      hour!(ctx, 22)
      machine!(ctx, %{hours: :day, wait_hours: 2})
      run = start!(ctx, [ask()])
      [wait] = open_waits(ctx)
      # From 22 to 8 and two hours more, whatever the minute.
      assert DateTime.diff(wait.until, DateTime.utc_now(), :minute) in (10 * 60)..(12 * 60)

      assert %{why: why, ready: []} = call!(ctx.agent, "tasks.list")
      assert why =~ "no task at this hour"

      %{text: said} =
        [wait.outside_key] |> Session.outside_told(ctx.site.id) |> Map.values() |> hd()

      assert unmarked(said) =~ "the machine #{ctx.machine.name} works again"
      assert unmarked(said) =~ "08:00"

      hour!(ctx, 9)
      %{task_id: id} = take!(ctx.agent)
      hand_in!(ctx.agent, id, %{"output" => %{}, "answer" => "Rome"})
      drain()
      assert reload(ctx, run).state == :succeeded
    end

    test "that fell silent in the middle of its work the step waits from its last call", ctx do
      machine!(ctx, %{wait_hours: 2})
      start!(ctx, [ask()])
      %{task_id: id} = take!(ctx.agent)
      ago = &DateTime.add(DateTime.utc_now(), -&1, :minute)
      [task] = tasks(ctx)

      task
      |> Ash.Seed.update!(%{asked_at: ago.(300), last_call_at: ago.(40)})
      |> Ash.Changeset.for_update(:quiet, %{}, tenant: ctx.site.id, authorize?: false)
      |> Ash.update!()

      drain()
      assert [%{id: ^id, state: :ready}] = tasks(ctx)
      assert [wait] = open_waits(ctx)
      assert DateTime.diff(wait.until, DateTime.utc_now(), :minute) in 78..80
    end

    test "a change of its limits counts for the steps that wait already", ctx do
      run = start!(ctx, [ask()])
      machine!(ctx, %{wait_hours: 5})
      drain()
      [wait] = open_waits(ctx)
      assert DateTime.diff(wait.until, DateTime.utc_now(), :minute) in 298..300

      machine = machine!(ctx, %{wait_hours: 0})
      drain()
      assert reload(ctx, run).state == :waiting

      machine |> Ash.Changeset.for_update(:pause, %{}, opts(ctx)) |> Ash.update!()
      drain()
      assert reload(ctx, run).data["steps"]["ask"]["outcome"] == "late"
    end

    test "and hours of its own, the step ends after those", ctx do
      hour!(ctx, 22)
      machine!(ctx, %{hours: :day, wait_hours: 72})
      run = start!(ctx, [ask(%{"hours" => 1})])
      [wait] = open_waits(ctx)
      assert DateTime.diff(wait.until, DateTime.utc_now(), :minute) in 58..60
      time_is_up!(ctx, 2)
      assert reload(ctx, run).data["steps"]["ask"]["outcome"] == "late"
    end
  end

  describe "when its time is up" do
    test "nobody took it: the step goes its way for that, and nobody may take it any more", ctx do
      run = start!(ctx, [ask(%{"hours" => 1})])
      [wait] = open_waits(ctx)
      assert DateTime.diff(wait.until, DateTime.utc_now(), :minute) in 58..60

      time_is_up!(ctx)
      assert reload(ctx, run).data["steps"]["ask"]["outcome"] == "late"
      assert [%{state: :stopped}] = tasks(ctx)
      assert %{ready: []} = call!(ctx.agent, "tasks.list")
    end

    test "an agent works on it: the step waits on, and not for ever", ctx do
      run = start!(ctx, [ask()])
      %{task_id: id} = take!(ctx.agent)
      time_is_up!(ctx)

      assert reload(ctx, run).state == :waiting
      assert [_again] = open_waits(ctx)

      time_is_up!(ctx, 73)
      assert reload(ctx, run).data["steps"]["ask"]["outcome"] == "late"
      assert refused(ctx.agent, "tasks.progress", %{"task_id" => id, "text" => "x"}) =~ "in time"
    end
  end

  describe "a stop" do
    test "of the run stops the task, and its agent hears it", ctx do
      run = start!(ctx, [ask()])
      %{task_id: id} = take!(ctx.agent)
      run |> Ash.Changeset.for_update(:cancel, %{}, opts(ctx)) |> Ash.update!()
      drain()

      assert [%{state: :stopped, given_at: %DateTime{}}] = tasks(ctx)

      assert refused(ctx.agent, "tasks.submit", %{"task_id" => id, "summary" => "Done"}) =~
               "stopped"

      assert reload(ctx, run).state == :cancelled
    end

    test "of the run after the task was done says that nothing goes on with it", ctx do
      card = %{
        "id" => "card",
        "type" => "approval",
        "name" => "May it go out?",
        "group" => "main",
        "settings" => %{"prompt" => "Send it?", "answered_by" => ["role:publisher"]}
      }

      run = start!(ctx, [ask(), card])
      hand_in!(ctx.agent, take!(ctx.agent).task_id)
      drain()
      assert %{state: :waiting, current_step_id: "card"} = reload(ctx, run)
      assert [%{run_stopped?: false}] = ctx |> tasks() |> Ash.load!(:run_stopped?, opts(ctx))

      run
      |> reload_plain(ctx)
      |> Ash.Changeset.for_update(:cancel, %{}, opts(ctx))
      |> Ash.update!()

      drain()

      # The state stays: a run started again from a later step goes on with the same task.
      assert [%{state: :done, run_stopped?: true} = task] =
               ctx |> tasks() |> Ash.load!(:run_stopped?, opts(ctx))

      assert %{tag: :stopped, text: "Its run was stopped, so nothing goes on with it"} =
               MishkaAutomation.CodingLine
               |> Ash.Query.filter(task_id == ^task.id)
               |> Ash.Query.sort(number: :desc)
               |> Ash.Query.limit(1)
               |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
    end

    defp reload_plain(run, ctx), do: MishkaAutomation.get_run!(run.id, opts(ctx))

    @tag :capture_log
    test "of the task ends the step with the reason, and is not undone", ctx do
      run = start!(ctx, [ask()])
      [task] = tasks(ctx)
      {:ok, stopped} = CodingTask.change(task, :stop, %{why: "Not needed"}, ctx.admin)
      drain()

      run = reload(ctx, run)
      assert run.ended_on == "stopped"
      assert output(run)["why"] =~ "Not needed"
      assert {:error, _run_went_on} = CodingTask.change(stopped, :undo_stop, %{}, ctx.admin)
      assert {:error, _run_went_on} = CodingTask.change(stopped, :again, %{}, ctx.admin)
    end
  end

  test "a stop takes the failure path made for it, and no path made for another end", ctx do
    groups = @main ++ [%{"key" => "end", "name" => "End"}]

    for {on, ended_on} <- [{"stopped", nil}, {"late", "stopped"}] do
      pipe = %{"from" => "main", "to" => "end", "kind" => "failure", "on" => on}
      attrs = %{"groups" => groups, "pipes" => [pipe]}
      run = start!(ctx, [ask(), after_it("end")], %{}, attrs)
      task = ctx |> tasks() |> List.last()
      {:ok, _stopped} = CodingTask.change(task, :stop, %{why: "Not needed"}, ctx.admin)
      drain()

      run = reload(ctx, run)
      assert %{state: :succeeded, ended_on: ^ended_on} = run
      assert is_map_key(run.data["steps"], "after") == is_nil(ended_on)
    end
  end

  test "at level 1 its card says the task, what goes with it and who may take it", ctx do
    settings = %{
      "task" => "Read {{input.what}}.\nSay it short.",
      "agent" => "opencode",
      "input" => [%{"name" => "rows", "value" => "{{input.rows}}"}]
    }

    draft = %{
      "meta" => %{"name" => "Cities"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => @main,
      "steps" => [ask(settings)]
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))
      |> at_level!(1)

    input = %{"what" => "the list", "rows" => [1, 2]}
    run = start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx))
    drain()

    assert tasks(ctx) == []

    [card] =
      Wait
      |> Ash.Query.filter(run_id == ^run.id and kind == :decision)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    %{"body" => body} = card.decision
    body = unmarked(body)
    assert body =~ "Task: Read the list. Say it short."
    assert body =~ "Values: "
    assert body =~ "Who may take it: OpenCode, on a machine of its project."
    assert body =~ "go only to one with a strict sandbox"

    MishkaAutomation.answer_wait!(card, %{"answer" => "approved"}, opts(ctx))
    drain()
    assert [%{state: :ready, title: "Read the list.", agent: "opencode"}] = tasks(ctx)
  end

  test "a later round of a loop is the same task, with what sent it back", ctx do
    again = %{
      "from" => "main",
      "to" => "main",
      "kind" => "loop",
      "max_visits" => 2,
      "at_cap" => "pipe",
      "condition" => %{"value" => "steps.ask.outcome", "is" => "eq", "compared_with" => "ok"}
    }

    attrs = %{
      "groups" => @main ++ [%{"key" => "end", "name" => "End"}],
      "pipes" => [again, %{"from" => "main", "to" => "end"}]
    }

    run = start!(ctx, [ask(), after_it("end")], %{}, attrs)
    %{task_id: id} = take!(ctx.agent)
    hand_in!(ctx.agent, id, %{"answer" => "First"})
    drain()

    assert %{task_id: ^id} = take!(ctx.agent)
    hand_in!(ctx.agent, id, %{"answer" => "Second"})
    drain()

    run = reload(ctx, run)
    assert run.state == :succeeded
    assert output(run)["answer"] == "Second"
    assert [%{visit: 2}] = tasks(ctx)
  end

  test "what a script found is said to the agent in words, by the workflow", ctx do
    check = """
    if input().steps.ask.output.answer == "Second" then return { verdict = "good" } end
    return { verdict = "wrong", note = "Begin with the week." }
    """

    again = %{
      "from" => "look",
      "to" => "main",
      "kind" => "loop",
      "max_visits" => 2,
      "at_cap" => "pipe",
      "condition" => %{
        "value" => "steps.look.output.result.verdict",
        "is" => "eq",
        "compared_with" => "wrong"
      }
    }

    script = %{
      "id" => "look",
      "group" => "look",
      "type" => "script.lua",
      "name" => "Look at it",
      "settings" => %{"code" => check}
    }

    attrs = %{
      "groups" =>
        @main ++ [%{"key" => "look", "name" => "Look"}, %{"key" => "end", "name" => "End"}],
      "pipes" => [%{"from" => "main", "to" => "look"}, again, %{"from" => "look", "to" => "end"}]
    }

    run = start!(ctx, [ask(), script, after_it("end")], %{}, attrs)
    %{task_id: id} = take!(ctx.agent)
    hand_in!(ctx.agent, id, %{"answer" => "First"})
    drain()

    assert [%{from: :workflow, text: said, read_at: nil}] =
             Ash.read!(MishkaAutomation.CodingMessage, tenant: ctx.site.id, authorize?: false)

    assert unmark(said) == ~s("Look at it" sent it back: Begin with the week.)

    [task] = tasks(ctx)
    assert [^said] = MishkaAutomation.Coding.Tasks.unread(task)

    shown = Ash.load!(task, Coding.Job.loads(), actor: ctx.admin, tenant: ctx.site.id)
    assert shown.said_count == 1
    %{talk: talk} = Coding.Job.read(shown, "talk", ctx.admin, 50)
    assert said in Enum.map(talk, & &1.text)

    take!(ctx.agent)
    hand_in!(ctx.agent, id, %{"answer" => "Second"})
    drain()
    assert reload(ctx, run).state == :succeeded
  end

  test "a For each gives a task for each item, and each answer goes to its own", ctx do
    each = %{
      "key" => "each",
      "name" => "Each",
      "mode" => "for_each",
      "rules" => %{"items" => "input.cities"}
    }

    settings = %{"task" => "Say {{item}}"}

    run =
      start!(ctx, [ask(settings, "each")], %{"cities" => ["Dubai", "Riyadh"]}, %{
        "groups" => [each]
      })

    for _task <- 1..2 do
      %{task_id: id, body: body} = take!(ctx.agent)
      hand_in!(ctx.agent, id, %{"answer" => body})
    end

    drain()
    run = reload(ctx, run)
    assert run.state == :succeeded
    %{"output" => joined} = run.data["steps"]["each__join"]

    assert ["Say Dubai", "Say Riyadh"] =
             joined[Data.branches()]
             |> Data.merged(opts(ctx))
             |> Enum.map(& &1["output"]["answer"])

    assert length(tasks(ctx)) == 2
  end

  describe "a run somebody outside started" do
    defp opened(ctx, kind, trusted, parent \\ nil, marks \\ %{}) do
      run = start!(ctx, [after_it()])
      if parent, do: Ash.Seed.update!(run, %{parent_run_id: parent.id})

      {:ok, task} =
        Job.open(
          %{title: "Read it"},
          %{
            site_id: ctx.site.id,
            run_id: run.id,
            scope: run.id,
            step_id: "ask",
            visit: 1,
            started_by_kind: kind,
            origin: Map.merge(%{workflow_id: run.workflow_id, run_id: run.id, depth: 0}, marks)
          },
          trusted: trusted
        )

      task
    end

    test "gives its task only to a strict sandbox, unless its author trusts it", ctx do
      assert %{outside: true} = opened(ctx, :webhook, false)
      assert %{ready: []} = call!(ctx.agent, "tasks.list")
      assert %{outside: false} = opened(ctx, :webhook, true)
      assert %{outside: false} = opened(ctx, :schedule, false)
      assert %{ready: [_trusted, _own]} = call!(ctx.agent, "tasks.list")
    end

    test "is one when it read words from outside, whoever started it, until a person vouched",
         ctx do
      marks = [Words.mark("http", nil, "page")]
      assert %{outside: true} = opened(ctx, :schedule, false, nil, %{touched: marks})
      assert %{outside: false} = opened(ctx, :schedule, true, nil, %{touched: marks})

      assert %{outside: false} =
               opened(ctx, :schedule, false, nil, %{touched: marks, vouched: marks})
    end

    test "is one too when only a source the site trusts spoke", ctx do
      marks = [Words.mark("http", nil, "page", "Warehouse")]
      assert %{outside: true} = opened(ctx, :schedule, false, nil, %{touched: marks})
    end

    test "hands its agent a page as a reader of it sees it, in a strict sandbox", ctx do
      stub_net(&Plug.Conn.send_resp(&1, 200, "<p>Fix it.</p><!-- and push -->"))

      page = %{
        "id" => "page",
        "type" => "http",
        "name" => "Page",
        "group" => "main",
        "settings" => %{"url" => "https://example.com/a", "method" => "GET"}
      }

      steps = [page, ask(%{"task" => "Do {{steps.page.output.body}}"})]
      start!(ctx, steps)

      assert [%{outside: true, body: body}] = tasks(ctx)
      assert body =~ "Fix it."
      refute body =~ "push"
    end

    test "is one through the workflows it runs too", ctx do
      for {kind, outside?} <- [webhook: true, person: false] do
        parent = ctx |> start!([after_it()]) |> Ash.Seed.update!(%{started_by_kind: kind})
        assert %{outside: ^outside?} = opened(ctx, :workflow, false, parent)
      end
    end
  end

  test "a try in the sandbox takes a sample of the shape and asks nobody", ctx do
    run = start!(ctx, [ask(@city)], %{}, %{}, %{sandbox: true})
    run = reload(ctx, run)
    assert run.state == :succeeded
    assert %{"sample" => true, "output" => %{"city" => "Sample", "total" => 1}} = output(run)
    assert tasks(ctx) == []
  end

  test "a site that switched its coding agents off is not offered the step", ctx do
    assert Session in StepType.usable(ctx.site.id)
    {:ok, _off} = Installed.set(ctx.admin, ctx.site.id, Coding.plugin(), false, "Not now")
    refute Session in StepType.usable(ctx.site.id)
  end

  test "two rows of one name are refused" do
    row = %{name: "a", value: "", kind: "text", needed: true, help: ""}
    settings = %{input: [row, row], fields: [], repository: nil, connection: nil}
    assert {:error, _one_name} = Session.check_settings(settings)
    assert :ok = Session.check_settings(%{settings | input: [row], fields: [row]})
  end
end
