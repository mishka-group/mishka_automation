# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Tasks.RepairsTest do
  @moduledoc """
  The repaired checks of a coding task (#423): what of its rounds is a repair and what is not, and, whole, that a check
  which failed and passed after a fix round becomes a lesson that waits. The agent, the runner, GitHub and the model are
  stand-ins; the commits are made with git.
  """
  # The steps of the scenario are plugged in on a global event, and the hub counts its calls on a table of the node.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Dev.Generator, only: [generate: 1, coding_task: 1]
  import MishkaAutomation.Test.Knowledge, only: [share_request: 1]
  import MishkaAutomation.Test.Lessons
  import MishkaAutomation.Test.{StandInAgent, StandInRunner}
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.Coding.Tasks.Repairs
  alias MishkaAutomation.{CodingSubmit, CodingTask, Knowledge, KnowledgeNote, LessonReview}
  alias MishkaAutomation.Test.{AI, CodeShelf, HandedIn}

  @shop "github.com/octo/shop"
  @lines ["lib/feed.ex:3: (Feed.list/1)", "1 test, 1 failure"]

  setup :automation_site

  describe "a repair" do
    setup ctx do
      task =
        [project_id: ctx.project.id, title: "Feed shows drafts"]
        |> Keyword.merge(opts(ctx))
        |> coding_task()
        |> generate()
        |> Ash.Seed.update!(%{repository_key: @shop, state: :done, fix_round: 1})

      %{task: task}
    end

    defp round!(ctx, number, results, more \\ %{}) do
      given = %{
        site_id: ctx.site.id,
        task_id: ctx.task.id,
        attempt: 1,
        round: number,
        fix_round: 0,
        base: String.duplicate("a", 40),
        summary: "Round #{number}",
        state: if(Enum.any?(results, &(&1["state"] == "failed")), do: :failed, else: :passed),
        results: results
      }

      Ash.Seed.seed!(CodingSubmit, Map.merge(given, more))
    end

    defp said(key, state, more \\ %{}),
      do: Map.merge(%{"key" => key, "at" => "head", "state" => state, "lines" => []}, more)

    defp found(ctx),
      do:
        for(one <- Repairs.of_task(ctx.task), do: {one.check, one.failed_round, one.passed_round})

    test "is a check that failed and passed later, the last that failed and the first that passed after",
         ctx do
      round!(ctx, 1, [said("test", "failed"), said("format", "failed"), said("credo", "passed")])
      round!(ctx, 2, [said("test", "failed", %{"lines" => @lines}), said("format", "passed")])
      round!(ctx, 3, [said("test", "passed"), said("format", "passed")])
      assert found(ctx) == [{"format", 1, 2}, {"test", 2, 3}]

      test = ctx.task |> Repairs.of_task() |> List.last()

      assert %{kind: :coding, about: "Feed shows drafts", repository_key: @shop, outside: false} =
               test

      assert test.before == Enum.join(@lines, "\n")
      assert test.after == "Round 3"
      assert test.task_id == ctx.task.id
    end

    test "is none where nothing passed later, where it had no result or was not asked for", ctx do
      round!(ctx, 1, [
        said("test", "failed"),
        said("format", "no_result"),
        said("credo", "failed")
      ])

      round!(ctx, 2, [said("test", "failed"), said("format", "passed")])
      assert found(ctx) == []
    end

    test "is none when the same commits were checked again", ctx do
      first = round!(ctx, 1, [said("test", "failed")])
      round!(ctx, 2, [said("test", "passed")], %{source_id: first.id})
      assert found(ctx) == []
      round!(ctx, 3, [said("test", "passed")])
      assert found(ctx) == [{"test", 1, 3}]
    end

    test "is none when the change switched the check off", ctx do
      off = %{"skips" => [%{"file" => "test/a_test.exs", "line" => 2, "said" => "@tag :skip"}]}
      round!(ctx, 1, [said("test", "failed")])
      round!(ctx, 2, [said("test", "passed", off)])
      assert found(ctx) == []
    end

    test "says when the work had read words from outside, and a task on no repository has none",
         ctx do
      round!(ctx, 1, [said("test", "failed")])
      round!(ctx, 2, [said("test", "passed")])
      assert [%{outside: true}] = Repairs.of_task(%{ctx.task | outside: true})
      assert Repairs.of_task(%{ctx.task | repository_key: nil}) == []
    end
  end

  describe "whole" do
    @describetag :tmp_dir

    setup :set_req_test_to_shared

    setup %{tmp_dir: dir} = ctx do
      HandedIn.repository!(dir, %{"lib/feed.ex" => "drafts\n"})
      {:ok, _made} = Knowledge.ensure_memories(ctx.site.id)

      commit = %{
        "sha" => HandedIn.base(dir),
        "commit" => %{"tree" => %{"sha" => HandedIn.tree(dir)}}
      }

      CodeShelf.stand!(%{
        "GET /repos/octo-org/site" => CodeShelf.repository(),
        "GET /repos/octo-org/site/branches/main" =>
          CodeShelf.branch("main", %{"commit" => commit})
      })

      CodeShelf.connection!(opts(ctx))
      stand_in = AI.stand_in!()
      AI.provider!(stand_in, opts(ctx) ++ [fallback: false, models: ["stand-in-small"]])

      ctx
      |> agent!(at_once: 5, owner_id: ctx.admin.id)
      |> Map.merge(%{dir: dir, stand_in: stand_in, runner: runner!(ctx)})
    end

    defp start!(ctx) do
      draft = %{
        "meta" => %{"name" => "Fixes"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "main", "name" => "Main"}],
        "steps" => [
          %{
            "id" => "fix",
            "type" => "agent.session",
            "name" => "Fix it",
            "group" => "main",
            "settings" => %{
              "task" => "Guests see drafts in the feed",
              "connection" => "Code",
              "repository" => CodeShelf.key(),
              "rounds" => 2,
              "checks" => ["test"]
            }
          }
        ]
      }

      workflow =
        %{project_id: ctx.project.id, draft: draft}
        |> published_workflow!(opts(ctx))
        |> at_level!(4)

      run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
      drain()
      {workflow, run}
    end

    defp hand!(ctx, id, files, states) do
      HandedIn.commit!(ctx.dir, "fix: guests see no draft", files)
      send_in!(ctx, hand_in!(ctx.agent, id), ctx.dir)
      check!(ctx.runner, ctx.dir, states)
      drain()
    end

    # The schedule's own look, on the engine's queue, and the jobs it makes, on the one of the evals.
    defp taught! do
      AshOban.Test.schedule_and_run_triggers({CodingTask, :teach}, queue: :automation)
      Oban.drain_queue(queue: :knowledge_eval)
    end

    # A job for the task, whether it is due or not: the job looks for itself.
    defp asked_again!(ctx, id) do
      CodingTask
      |> Ash.get!(id, tenant: ctx.site.id, authorize?: false)
      |> AshOban.run_trigger(:teach)

      Oban.drain_queue(queue: :knowledge_eval)
    end

    test "a check that failed and was repaired becomes a lesson of its repository, once", ctx do
      {workflow, run} = start!(ctx)
      %{task_id: id} = take!(ctx.agent)

      hand!(ctx, id, %{"test/feed_test.exs" => "assert\n", "lib/feed.ex" => "some\n"}, %{
        "test" => {"failed", @lines}
      })

      asked_again!(ctx, id)
      assert Ash.read!(LessonReview, tenant: ctx.site.id, authorize?: false) == []

      assert %{result: "failed"} = hand_in!(ctx.agent, id)
      hand!(ctx, id, %{"lib/feed.ex" => "published\n"}, %{})
      says!(ctx.stand_in, %{"does" => "new", "lesson" => "Filter drafts in every list."})
      taught!()

      said = JSON.encode!(AI.assert_asked(ctx.stand_in).body)
      assert said =~ "Guests see drafts in the feed"
      assert said =~ "1 test, 1 failure"

      assert [%{state: :done, came: :new, check: "test"} = review] =
               Ash.read!(LessonReview, tenant: ctx.site.id, authorize?: false)

      assert {review.task_id, review.run_id, review.workflow_id} == {id, run.id, workflow.id}

      note =
        Ash.get!(KnowledgeNote, review.note_id,
          action: :engine_read,
          tenant: ctx.site.id,
          authorize?: false
        )

      assert %{state: :needs_approval, scope: :workflow, about_step_id: "fix"} = note
      assert note.about_repository == review.repository_key
      assert note.about_repository =~ CodeShelf.key()
      assert %{to_scope: :repository} = share_request(note)
      assert [%{kind: :coding, task_id: ^id, failed_round: 1, passed_round: 2}] = evidence(review)

      # Looked at once: no second question, and no second review.
      asked_again!(ctx, id)
      assert [_one] = Ash.read!(LessonReview, tenant: ctx.site.id, authorize?: false)
    end
  end
end
