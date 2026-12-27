# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Eval.SuiteTest do
  @moduledoc """
  The suite "Coding agents" of Evals (#24), whole: a run gives a machine the task of each case, waits outside
  its job, and says what the server's checks said. The agent and the server runner are stand-ins; the commits
  are made with git.
  """
  # The commits, and the engine's event of plugins, are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Evals, except: [drain!: 0, run!: 1, run!: 2]
  import MishkaAutomation.Test.StandInRunner

  alias MishkaAutomation.Coding.{Checks, Tasks}
  alias MishkaAutomation.Coding.Eval.{Machine, OnlyIn, Solved, Subject}
  alias MishkaAutomation.Coding.Machines.Price
  alias MishkaAutomation.{CodingTask, Evals, EvalSuite}
  alias MishkaAutomation.Test.{CodeShelf, HandedIn}
  alias MishkaCmsCore.Install.Extensions

  @moduletag :tmp_dir
  @key "automation.coding"

  # A runner's agent is sent to a site on https, or on this computer.
  setup do: shop!("shop")

  setup %{tmp_dir: dir} = ctx do
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    CodeShelf.connection!(opts(ctx))
    HandedIn.repository!(dir, %{"lib/feed.ex" => "drafts\n"})
    sha = HandedIn.base(dir)

    CodeShelf.stand!(%{
      "GET /repos/octo-org/site" => CodeShelf.repository(),
      "GET /repos/octo-org/site/git/commits/#{sha}" => %{
        "sha" => sha,
        "tree" => %{"sha" => HandedIn.tree(dir)}
      }
    })

    %{dir: dir, suite: suite!(ctx.site, @key, reader: ctx.admin)}
  end

  defp shop!(name),
    do: automation_site(%{site: create_site!(name: name, host: name <> ".localhost")})

  defp case!(ctx, name, opts \\ []) do
    input =
      Map.merge(
        %{
          "project_id" => ctx.project.id,
          "repository" => CodeShelf.key(),
          "base" => HandedIn.base(ctx.dir),
          "title" => name,
          "body" => "Guests see drafts in the feed.",
          "checks" => ["format", "test"],
          "rounds" => 1
        },
        opts[:input] || %{}
      )

    may = if opts[:may], do: [{"coding.only_in", %{"paths" => opts[:may]}}], else: []
    example!(ctx.suite, name, input: input, expect: ["coding.solved" | may])
  end

  # One turn of the job, as a runner of Oban gives it: a run that waits is asked again only later.
  defp turn! do
    Oban.drain_queue(
      queue: :knowledge_eval,
      with_safety: false,
      with_scheduled: true,
      with_recursion: false
    )
  end

  defp asked!(ctx) do
    :ok = Evals.ask(@key, ctx.site.id, "hand")
    turn!()
    last_run(ctx.suite)
  end

  defp tasks(site) do
    CodingTask
    |> Ash.Query.sort(id: :asc)
    |> Ash.read!(tenant: site.id, authorize?: false)
  end

  defp task(ctx, title), do: Enum.find(tasks(ctx.site), &(&1.title == title))

  defp claimed!(ctx, title) do
    {:ok, task} = Tasks.claim(ctx.machine, task(ctx, title).id)
    task
  end

  defp fixed!(dir) do
    dir
    |> HandedIn.commit!("test: guests see no draft", %{"test/feed_test.exs" => "assert\n"})
    |> HandedIn.commit!("fix: guests see no draft", %{"lib/feed.ex" => "published\n"})
  end

  # The agent hands in what is in the repository now, and the server says `states` of it.
  defp round!(ctx, task, states \\ %{}) do
    send_in!(ctx, Checks.hand_in(task, "Guests see no draft"), ctx.dir)
    check!(ctx.runner, ctx.dir, states)
    task(ctx, task.title)
  end

  defp ago!(task, field, minutes) do
    Ash.Seed.update!(task, %{field => DateTime.add(DateTime.utc_now(), -minutes, :minute)})
  end

  defp ready!(ctx), do: Map.merge(ctx, %{runner: runner!(ctx), machine: ready_machine!(ctx)})

  describe "a case" do
    test "is solved when the server's checks pass, with its files, rounds, time and cost", ctx do
      ctx = ready!(ctx)
      case!(ctx, "The feed", may: ["lib", "test/**"])

      run = asked!(ctx)
      assert %{state: :running, results: [], model: "claude-haiku-5-5"} = run
      assert %{"waiting" => [_one], "machine" => machine} = run.about
      assert machine == to_string(ctx.machine.name)

      assert [%{kind: :eval, state: :ready, rounds: 1, made_by_id: by} = task] = tasks(ctx.site)
      assert {task.only_machine_id, by} == {ctx.machine.id, ctx.admin.id}
      assert Decimal.equal?(task.budget, 1)

      # Asked again, it finds the same task.
      turn!()
      assert [%{state: :ready}] = tasks(ctx.site)

      task = claimed!(ctx, "The feed")
      fixed!(ctx.dir)
      over = round!(ctx, task)
      assert %{state: :done, pull_request: nil} = over
      Ash.Seed.update!(over, %{cost: Decimal.new("0.12")})
      ago!(over, :claimed_at, 4)

      turn!()
      run = last_run(ctx.suite)
      assert %{state: :done, passed: true, passing: 1} = run
      assert Decimal.equal?(run.cost, "0.12")
      assert [%{state: :pass, tries: [try], ms: ms}] = run.results
      assert ms >= 239_000

      assert %{
               "ended" => "passed",
               "rounds_used" => 0,
               "checks" => [%{"key" => "format", "state" => "passed"}, %{"key" => "test"}],
               "files" => files
             } = try["outcome"]

      assert ["lib/feed.ex", "test/feed_test.exs"] ==
               files |> Enum.map(& &1["path"]) |> Enum.sort()

      assert %{fields: fields, link: %{path: path}} = Subject.shown(try["outcome"])
      assert path =~ task.id
      assert Enum.any?(fields, fn {_label, text} -> unmarked(text) =~ "2 of 2 passed" end)
    end

    test "that changes what it may not fails there, though its checks pass", ctx do
      ctx = ready!(ctx)
      case!(ctx, "The feed", may: ["lib"])
      asked!(ctx)
      task = claimed!(ctx, "The feed")
      fixed!(ctx.dir)
      round!(ctx, task)
      turn!()

      assert_example(last_run(ctx.suite), "The feed",
        state: :fail,
        reason: "It also changed test/feed_test.exs."
      )
    end

    test "is not solved after its last fix round, and names what said no", ctx do
      ctx = ready!(ctx)
      case!(ctx, "The feed")
      asked!(ctx)
      task = claimed!(ctx, "The feed")
      fixed!(ctx.dir)

      assert %{state: :writing, fix_round: 1} = task = round!(ctx, task, %{"test" => "failed"})
      HandedIn.commit!(ctx.dir, "fix: once more", %{"lib/feed.ex" => "still\n"})
      assert %{state: :failed} = round!(ctx, task, %{"test" => "failed"})
      turn!()

      assert %{passed: false, results: [%{state: :fail, tries: [try]}]} = last_run(ctx.suite)
      assert %{"ended" => "failed", "rounds_used" => 1} = try["outcome"]
      assert Enum.any?(try["outcome"]["checks"], &(&1["state"] == "failed"))
    end

    test "that takes longer than its minutes is stopped and not solved", ctx do
      ctx = ready!(ctx)
      case!(ctx, "The feed", input: %{"minutes" => 5})
      asked!(ctx)
      ctx |> claimed!("The feed") |> ago!(:claimed_at, 6)
      turn!()

      assert %{state: :stopped, stopped_by_id: nil} = task(ctx, "The feed")

      assert_example(last_run(ctx.suite), "The feed",
        state: :fail,
        reason: "It took longer than its 5 minutes."
      )
    end

    test "a person stopped, or its machine never came for, says nothing of the agent", ctx do
      ctx = ready!(ctx)
      case!(ctx, "Stopped")
      case!(ctx, "Never taken")
      asked!(ctx)

      {:ok, _over} =
        ctx |> task("Stopped") |> CodingTask.change(:stop, %{why: "Not now"}, ctx.admin)

      ctx |> task("Never taken") |> ago!(:inserted_at, 61)
      ago!(ctx.machine, :last_seen_at, 61)
      turn!()

      run = last_run(ctx.suite)
      assert %{state: :done, no_result: 2} = run

      assert_example(run, "Never taken",
        state: :no_result,
        reason: "Its machine was not there for 60 minutes."
      )

      assert_example(run, "Stopped", state: :no_result, reason: "Not now")
      assert %{state: :stopped} = task(ctx, "Never taken")
    end

    test "an agent asks nobody", ctx do
      ctx = ready!(ctx)
      case!(ctx, "The feed")
      asked!(ctx)
      task = claimed!(ctx, "The feed")
      assert {:error, why} = Tasks.Ask.ask(task, %{}, 0)
      assert why =~ "Decide yourself"
    end
  end

  describe "a run" do
    test "waits for two cases at a time, and its cap holds what they may still cost", ctx do
      ctx = ready!(ctx)
      for name <- ["One", "Two", "Three"], do: case!(ctx, name)
      asked!(ctx)
      assert length(tasks(ctx.site)) == 2

      EvalSuite
      |> Ash.get!(ctx.suite.id, tenant: ctx.site.id, authorize?: false)
      |> Ash.Seed.update!(%{cap: Decimal.new("1.5")})

      {:ok, _stopped} = stop!(ctx)
      assert Enum.all?(tasks(ctx.site), &(&1.state == :stopped))

      asked!(ctx)
      assert length(tasks(ctx.site)) == 3
    end

    test "that a person stops ends its tasks, and leaves those of another site", ctx do
      ctx = ready!(ctx)
      other = shop!("other") |> Map.put(:dir, ctx.dir)
      CodeShelf.connection!(opts(other))
      other = other |> ready!() |> Map.put(:suite, suite!(other.site, @key, reader: other.admin))
      case!(ctx, "Here")
      case!(other, "There")
      asked!(ctx)
      asked!(other)

      {:ok, _stopped} = stop!(ctx)
      assert [%{title: "Here", state: :stopped, stopped_why: why}] = tasks(ctx.site)
      assert why =~ "is over"
      assert [%{title: "There", state: :ready}] = tasks(other.site)
    end

    test "costs nothing at worst on a machine whose model is free", ctx do
      ctx = ready!(ctx)
      case = case!(ctx, "The feed", input: %{"dollars" => "2.5"})
      assert {:ok, %{state: state}} = Subject.prepare(ctx.suite, %{})
      assert Decimal.equal?(Subject.worst(case, state), "2.5")

      free = Price.free("claude-haiku-5-5")

      {:ok, _machine} =
        MishkaAutomation.CodingMachine.change(ctx.machine, :edit, %{price: free}, ctx.admin)

      assert {:ok, %{state: state}} = Subject.prepare(ctx.suite, %{})
      assert Decimal.equal?(Subject.worst(case, state), 0)
    end
  end

  defp stop!(ctx) do
    ctx.suite
    |> last_run()
    |> Ash.Changeset.for_update(:stop, %{}, opts(ctx))
    |> Ash.update()
  end

  describe "with nothing to run on" do
    test "the suite says in one sentence what is missing, on each site its own", ctx do
      other = shop!("other")
      ids = [ctx.site.id, other.site.id]
      none = "no paired machine that starts an agent by itself"
      assert Machine.unready(ids) == Map.new(ids, &{&1, none})

      case!(ctx, "The feed")
      assert %{state: :failed, why: _hand} = run = asked!(ctx)
      assert tasks(ctx.site) == []
      assert run.failure =~ "Pair one on the page Coding agents."
      assert %{path: "/admin/dashboard/automation/agents"} = Subject.remedy(ctx.suite)

      machine = ready_machine!(ctx)
      assert Machine.unready([ctx.site.id]) == %{ctx.site.id => "no server runner for the checks"}
      runner!(ctx)
      assert Machine.unready([ctx.site.id]) == %{}
      assert Subject.remedy(ctx.suite) == nil

      Ash.Seed.update!(machine, %{paused_at: DateTime.utc_now()})
      assert {:error, why} = Machine.pick(ctx.site.id, [ctx.project.id])
      assert why =~ "It is paused."
      assert Machine.unready(ids) == Map.new(ids, &{&1, none})
    end
  end

  describe "what a case may be" do
    test "another site's project, a short commit and too many dollars are refused", ctx do
      other = shop!("other")
      context = %{site_id: ctx.site.id, actor: ctx.admin}

      input = %{
        "project_id" => ctx.project.id,
        "repository" => CodeShelf.key(),
        "title" => "The feed",
        "body" => "Drafts"
      }

      assert {:ok, %{"dollars" => "1", "minutes" => 30, "rounds" => 2}} =
               Subject.input(input, context)

      for {more, words} <- [
            {%{"project_id" => other.project.id}, "project"},
            {%{"base" => "abc123"}, "whole hash"},
            {%{"dollars" => "900"}, "Between"},
            {%{"repository" => "octo org/site"}, "owner/name"},
            {%{"checks" => ["gone"]}, "None of the checks"},
            {%{"title" => ""}, "A case needs"}
          ] do
        assert {:error, why} = input |> Map.merge(more) |> Subject.input(context)
        assert {more, why =~ words} == {more, true}
      end
    end

    test "work that was never handed in is not solved, and changed nothing", _ctx do
      cut = %{data: %{"ended" => "cut_off", "why" => "It took longer.", "files" => nil}}
      assert %{status: :fail, reason: "It took longer."} = Solved.grade(cut, nil, %{})
      assert %{status: :skipped} = OnlyIn.grade(cut, %{paths: ["lib"]}, %{})
    end
  end
end
