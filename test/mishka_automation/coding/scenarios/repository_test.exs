# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Scenarios.RepositoryTest do
  @moduledoc """
  The step Coding agent on a repository (#40), whole: a run gives the task, an agent hands commits
  in, the site's server runner checks them, and the next steps get the branch, the change and the
  evidence. The agent, the runner and GitHub are stand-ins; the commits are made with git.
  """
  # Step types are plugged in on a global event, and the hub counts its calls on a table of the node.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.{StandInAgent, StandInRunner}
  import Req.Test, only: [set_req_test_to_shared: 1]

  require Ash.Query

  alias MishkaAutomation.{CheckPack, CodingTask, Finding, Scope, StepCheck, Wait}
  alias MishkaAutomation.Coding.Checks
  alias MishkaAutomation.Coding.Step.Session
  alias MishkaAutomation.Evals.Packs
  alias MishkaAutomation.Test.{CodeShelf, HandedIn, Work}

  @moduletag :tmp_dir

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)
    Work.reset()
  end

  setup :set_req_test_to_shared
  setup :automation_site

  setup %{tmp_dir: dir} = ctx do
    HandedIn.repository!(dir, %{"lib/feed.ex" => "drafts\n"})
    base = CodeShelf.branch("main", %{"commit" => commit(HandedIn.base(dir), HandedIn.tree(dir))})
    shelf(%{"GET /repos/octo-org/site/branches/main" => base})
    connection = CodeShelf.connection!(opts(ctx))

    ctx
    |> agent!(at_once: 5, owner_id: ctx.admin.id)
    |> Map.merge(%{dir: dir, connection: connection})
  end

  defp shelf(more),
    do: CodeShelf.stand!(Map.merge(%{"GET /repos/octo-org/site" => CodeShelf.repository()}, more))

  defp commit(sha, tree), do: %{"sha" => sha, "commit" => %{"tree" => %{"sha" => tree}}}

  defp fix(settings \\ %{}, id \\ "fix", group \\ "main") do
    %{
      "id" => id,
      "type" => "agent.session",
      "name" => "Fix it",
      "group" => group,
      "settings" =>
        Map.merge(
          %{
            "task" => "Guests see drafts in the feed",
            "connection" => "Code",
            "repository" => CodeShelf.key()
          },
          settings
        )
    }
  end

  defp after_it(group \\ "main"),
    do: %{"id" => "after", "type" => "test.work", "name" => "After", "group" => group}

  defp start!(ctx, steps, attrs \\ %{}, run \\ %{}) do
    draft =
      Map.merge(
        %{
          "meta" => %{"name" => "Fixes"},
          "triggers" => [%{"type" => "manual"}],
          "groups" => [%{"key" => "main", "name" => "Main"}],
          "steps" => steps
        },
        attrs
      )

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))
      |> at_level!(4)

    run = start_run!(Map.merge(%{workflow_id: workflow.id}, run), opts(ctx))
    drain()
    run
  end

  defp reload(ctx, run), do: MishkaAutomation.get_run!(run.id, [load: :ended_on] ++ opts(ctx))
  defp output(run, id \\ "fix"), do: run.data["steps"][id]["output"]

  defp tasks(ctx) do
    CodingTask
    |> Ash.Query.sort(id: :asc)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  defp fixed!(dir) do
    dir
    |> HandedIn.commit!("test: guests see no draft", %{"test/feed_test.exs" => "assert\n"})
    |> HandedIn.commit!("fix: guests see no draft", %{"lib/feed.ex" => "published\n"})
  end

  # The agent hands in what is in the repository now, and the server says `states` of it.
  defp round!(ctx, runner, id, states \\ %{}) do
    send_in!(ctx, hand_in!(ctx.agent, id, %{"answer" => "Guests see no draft"}), ctx.dir)
    work = check!(runner, ctx.dir, states)
    drain()
    work
  end

  test "the next step gets the branch, the tree, the change and the evidence", ctx do
    runner = runner!(ctx)
    run = start!(ctx, [fix(), after_it()])
    assert %{state: :waiting, current_step_id: "fix"} = reload(ctx, run)

    task = take!(ctx.agent)
    assert task.repository == CodeShelf.key()
    assert task.base == HandedIn.base(ctx.dir)
    assert task.branch =~ ~r/\Aauto\/guests-see-drafts-in-the-[0-9a-f]{6}\z/
    assert task.how =~ "Do not push"

    fixed!(ctx.dir)
    round!(ctx, runner, task.task_id)

    run = reload(ctx, run)
    assert run.state == :succeeded
    branch = task.branch
    tree = HandedIn.tree(ctx.dir)

    assert %{
             "branch" => ^branch,
             "tree" => ^tree,
             "answer" => "Guests see no draft",
             "diff" => diff,
             "changes" => changes,
             "evidence" => %{"first" => true, "checks" => checks}
           } = output(run)

    assert diff =~ "-drafts\n+published"

    assert %{"added" => 1, "removed" => 1} = Enum.find(changes, &(&1["path"] == "lib/feed.ex"))

    assert Enum.map(checks, & &1["state"]) ==
             for(_check <- Checks.wanted(%{checks: []}), do: "passed")

    assert Enum.all?(Work.effects(), fn {_key, times} -> times == 1 end)

    assert [%{state: :done, stage: :review, connection_id: connection}] = tasks(ctx)
    assert connection == ctx.connection.id

    assert refused(ctx.agent, "tasks.submit", %{"task_id" => task.task_id, "summary" => "Done"}) =~
             "do not push"
  end

  test "a failed check is a fix round, and the last one ends the step on \"failed\"", ctx do
    runner = runner!(ctx)
    run = start!(ctx, [fix(%{"rounds" => 1, "checks" => ["test", "format"]}), after_it()])
    %{task_id: id} = take!(ctx.agent)

    fixed!(ctx.dir)
    work = round!(ctx, runner, id, %{"test" => "failed"})
    assert Enum.sort(Enum.map(work["checks"], & &1["key"])) == ["format", "test"]
    assert reload(ctx, run).state == :waiting
    assert [%{state: :writing, fix_round: 1}] = tasks(ctx)

    assert %{result: "failed", fix_rounds_left: 0, failed: [%{check: "test"}]} =
             hand_in!(ctx.agent, id)

    HandedIn.commit!(ctx.dir, "fix: once more", %{"lib/feed.ex" => "only published\n"})
    round!(ctx, runner, id, %{"test" => "failed"})

    run = reload(ctx, run)
    assert run.ended_on == "failed"
    assert Work.effects() == %{}

    assert %{"why" => why, "branch" => _branch, "diff" => _diff, "evidence" => evidence} =
             given = output(run)

    assert unmarked(why) =~ "It has no fix round left"
    assert %{"first" => false} = evidence
    refute Map.has_key?(given, "tree")

    # Its run went on, so nobody runs the checks of that task again.
    [task] = tasks(ctx)
    assert {:error, sentence} = Checks.run_again(task, ctx.admin)
    assert sentence =~ "Its run went on"
  end

  test "checks that can't say anything end it too, and say why", ctx do
    runner = runner!(ctx)
    run = start!(ctx, [fix(%{"checks" => ["test", "dialyzer"]})])
    %{task_id: id} = take!(ctx.agent)
    fixed!(ctx.dir)
    round!(ctx, runner, id, %{"dialyzer" => "no_result"})

    run = reload(ctx, run)
    assert run.ended_on == "failed"
    assert unmarked(output(run)["why"]) =~ "have no result: Dialyzer said nothing."
  end

  test "a later round of a loop goes on with the same branch", ctx do
    runner = runner!(ctx)

    again = %{
      "from" => "main",
      "to" => "main",
      "kind" => "loop",
      "max_visits" => 2,
      "at_cap" => "pipe",
      "condition" => %{"value" => "steps.fix.outcome", "is" => "eq", "compared_with" => "ok"}
    }

    attrs = %{
      "groups" => [%{"key" => "main", "name" => "Main"}, %{"key" => "end", "name" => "End"}],
      "pipes" => [again, %{"from" => "main", "to" => "end"}]
    }

    run = start!(ctx, [fix(), after_it("end")], attrs)
    %{task_id: id, branch: branch} = take!(ctx.agent)
    fixed!(ctx.dir)
    round!(ctx, runner, id)

    assert %{task_id: ^id, branch: ^branch} = take!(ctx.agent)
    HandedIn.commit!(ctx.dir, "fix: the title too", %{"lib/feed.ex" => "published only\n"})
    round!(ctx, runner, id)

    run = reload(ctx, run)
    assert run.state == :succeeded
    assert %{"branch" => ^branch, "diff" => diff} = output(run)
    assert diff =~ "published only"
    assert output(run)["tree"] == HandedIn.tree(ctx.dir)
  end

  test "two steps side by side get two branches", ctx do
    runner!(ctx)

    attrs = %{"groups" => [%{"key" => "main", "name" => "Main", "mode" => "together"}]}
    start!(ctx, [fix(%{}, "one"), fix(%{}, "two")], attrs)
    assert [%{branch: one}, %{branch: two}] = tasks(ctx)
    assert is_binary(one) and is_binary(two) and one != two
  end

  describe "with a pack among its Checks" do
    defp packed(profile, settings \\ %{}),
      do: Map.put(fix(settings), "checks", [Packs.ref("elixir", profile)])

    defp keys(work), do: Enum.sort(Enum.map(work["checks"], & &1["key"]))
    defp findings(ctx), do: Ash.read!(Finding, tenant: ctx.site.id, authorize?: false)

    defp verdicts(ctx, run) do
      StepCheck
      |> Ash.Query.filter(run_id == ^run.id)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)
      |> Map.new(&{&1.check, {&1.status, &1.pack, &1.when_fails}})
    end

    test "it is done only when the pack passes, after a fix round that says where", ctx do
      runner = runner!(ctx)
      run = start!(ctx, [packed("light", %{"rounds" => 1}), after_it()])
      %{task_id: id} = take!(ctx.agent)
      fixed!(ctx.dir)

      lines = ["  1) test guests see no draft (Site.FeedTest)", "     test/feed_test.exs:12"]
      work = round!(ctx, runner, id, %{"test" => {"failed", lines}})
      assert keys(work) == ["compile", "format", "test"]
      assert reload(ctx, run).state == :waiting

      assert %{result: "failed", failed: [%{check: "test", found: [%{file: file, line: 12}]}]} =
               hand_in!(ctx.agent, id)

      assert file == "test/feed_test.exs"

      HandedIn.commit!(ctx.dir, "fix: once more", %{"lib/feed.ex" => "only published\n"})
      round!(ctx, runner, id)
      assert reload(ctx, run).state == :succeeded
      assert %{"after" => _done} = reload(ctx, run).data["steps"]

      assert verdicts(ctx, run) ==
               Map.new(["compile", "format", "test"], &{&1, {:pass, "elixir", :note}})

      assert findings(ctx) == []
    end

    test "a weak spot takes two people to be known, and then stops no work, until there is more",
         ctx do
      runner = runner!(ctx)
      spot = "lib/feed.ex:3: XSS.Raw: XSS"
      settings = %{"rounds" => 0}

      go = fn lines ->
        run = start!(ctx, [packed("standard", settings), after_it()])
        %{task_id: id} = take!(ctx.agent)
        round!(ctx, runner, id, %{"sobelow" => {"failed", lines}})
        reload(ctx, run)
      end

      fixed!(ctx.dir)
      run = go.([spot])
      assert run.ended_on == "failed"
      assert verdicts(ctx, run)["sobelow"] == {:fail, "elixir", :note}

      assert [finding] = findings(ctx)

      assert %{
               security: true,
               seen: :new,
               place: "lib/feed.ex:3",
               said: "XSS.Raw: XSS",
               about: "lib/feed.ex",
               pack: "elixir"
             } = finding

      assert {:error, _alone} = Scope.update(finding, :know, %{why: "Our own text"}, ctx.admin)
      {:ok, _asked} = Scope.update(finding, :ask_known, %{why: "Our own text"}, ctx.admin)

      second =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      [card] =
        Wait
        |> Ash.Query.filter(purpose == :extension and state == :open)
        |> Ash.read!(opts(ctx))

      yes = %{"answer" => "approved"}
      MishkaAutomation.answer_wait!(card, yes, actor: second, tenant: ctx.site.id)

      run = go.([spot])
      assert run.state == :succeeded and is_nil(run.ended_on)
      checks = output(run)["evidence"]["checks"]
      assert %{"why" => why} = Enum.find(checks, &(&1["key"] == "sobelow"))
      assert unmarked(why) =~ "is known"

      assert go.([spot, spot]).ended_on == "failed"

      # So much was printed that a new one may have been cut off.
      assert go.([spot | List.duplicate("Checked a file.", 99)]).ended_on == "failed"
    end

    test "a change that tells a check to look away does not pass it, until the line is out",
         ctx do
      runner = runner!(ctx)
      run = start!(ctx, [packed("standard", %{"rounds" => 1}), after_it()])
      %{task_id: id} = take!(ctx.agent)

      away = "# sobelow_skip [\"XSS.Raw\"]\nraw(title)\n"
      HandedIn.commit!(ctx.dir, "test: it fails", %{"test/feed_test.exs" => "fails\n"})
      HandedIn.commit!(ctx.dir, "fix: the feed", %{"lib/feed.ex" => away})
      round!(ctx, runner, id)

      assert %{result: "failed", failed: [%{check: "sobelow", why: why, found: [place]}]} =
               hand_in!(ctx.agent, id)

      assert unmarked(why) =~ "switches this check off, in lib/feed.ex:1."
      assert %{file: "lib/feed.ex", line: 1} = place

      HandedIn.commit!(ctx.dir, "fix: escape it", %{"lib/feed.ex" => "escape(title)\n"})
      round!(ctx, runner, id)
      assert reload(ctx, run).state == :succeeded
      assert verdicts(ctx, run)["sobelow"] == {:pass, "elixir", :note}
    end

    test "a pack that is off asks for nothing, so the usual checks run", ctx do
      {:ok, pack} = Scope.create(CheckPack, :own, %{key: "elixir"}, ctx.admin, ctx.site.id)
      {:ok, pack} = Scope.update(pack, :ask_switch_off, %{reason: "It moves."}, ctx.admin)
      Ash.update!(pack, %{check_id: "*", yes: true}, action: :check_agreed, authorize?: false)
      runner!(ctx)
      start!(ctx, [packed("strict")])
      assert [%{checks: []}] = tasks(ctx)
    end
  end

  test "the checks of JavaScript run in its folder, with the limit its author set", ctx do
    runner = runner!(ctx)

    settings = %{
      "checks" => ["js.lint", "js.bundle"],
      "js_folder" => "assets",
      "js_most_kb" => 120
    }

    start!(ctx, [fix(settings)])
    %{task_id: id} = take!(ctx.agent)
    fixed!(ctx.dir)

    lines = Map.new(round!(ctx, runner, id)["checks"], &{&1["key"], &1["run"]})
    assert lines["js.lint"] =~ "folder='assets'"
    refute lines["js.lint"] =~ "most_kb"
    assert lines["js.bundle"] =~ "most_kb='120'"

    assert {:error, _not_a_folder} =
             %{"task" => "Fix it", "js_folder" => "assets; rm -rf /"}
             |> Session.Settings.builder()
  end

  describe "it gives no task" do
    @tag :capture_log
    test "while the site has no server runner", ctx do
      run = reload(ctx, start!(ctx, [fix()]))
      assert run.state == :failed
      assert tasks(ctx) == []
    end

    @tag :capture_log
    test "through a connection its project may not use, or one that keeps no code", ctx do
      runner!(ctx)
      other = MishkaAutomation.Test.Factory.create_project!(%{name: "Elsewhere"}, opts(ctx))

      MishkaAutomation.update_connection!(
        ctx.connection,
        %{who: :projects, project_ids: [other.id]},
        opts(ctx)
      )

      MishkaAutomation.create_connection!(
        %{
          name: "Pager",
          kind: "bearer",
          secret: CodeShelf.token(),
          base_url: "https://93.184.215.14"
        },
        opts(ctx)
      )

      for name <- ["Code", "Pager"] do
        assert reload(ctx, start!(ctx, [fix(%{"connection" => name})])).state == :failed
      end

      assert tasks(ctx) == []
    end
  end

  test "what it hands on opens the pull request, and only that tree", ctx do
    runner = runner!(ctx)

    open = %{
      "id" => "open",
      "type" => "github.pull_request",
      "name" => "Open it",
      "group" => "main",
      "settings" => %{
        "connection" => "Code",
        "repository" => CodeShelf.key(),
        "branch" => "{{steps.fix.output.branch}}",
        "tree" => "{{steps.fix.output.tree}}",
        "title" => "Guests see no draft",
        "body" => "{{steps.fix.output.answer}}"
      }
    }

    run = start!(ctx, [fix(), open])
    %{task_id: id, branch: branch} = take!(ctx.agent)
    fixed!(ctx.dir)
    head = HandedIn.head(ctx.dir)
    pushed = "GET /repos/octo-org/site/branches/" <> URI.encode_www_form(branch)

    shelf(%{
      pushed => CodeShelf.branch(branch, %{"commit" => commit(head, HandedIn.tree(ctx.dir))}),
      "GET /repos/octo-org/site/pulls" => [],
      "POST /repos/octo-org/site/pulls" => {201, CodeShelf.pull(branch, 7, head)}
    })

    round!(ctx, runner, id)

    run = reload(ctx, run)
    assert run.state == :succeeded
    assert %{"number" => 7, "branch" => ^branch} = output(run, "open")
    assert_received {:asked, "POST /repos/octo-org/site/pulls", %{body: %{"head" => ^branch}}}
  end

  test "a try in the sandbox takes a sample of all of it and asks nobody", ctx do
    CodeShelf.silent!()
    run = reload(ctx, start!(ctx, [fix()], %{}, %{sandbox: true}))
    assert run.state == :succeeded

    assert %{"sample" => true, "branch" => _branch, "tree" => _tree, "evidence" => %{}} =
             output(run)

    assert tasks(ctx) == []
  end

  test "a repository needs the connection that reaches it" do
    settings = %{input: [], fields: [], repository: "octo-org/site", connection: nil}
    assert {:error, sentence} = Session.check_settings(settings)
    assert sentence =~ "Pick the connection"
    assert :ok = Session.check_settings(%{settings | connection: "Code"})
  end
end
