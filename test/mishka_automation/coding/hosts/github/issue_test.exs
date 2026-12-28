# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub.IssueTest do
  @moduledoc """
  The step `github.issue` in the real engine, against answers written from GitHub's docs, not recorded
  (`MishkaAutomation.Test.CodeShelf`): what it hands on, whose words they are, and that it asks nothing
  when the run names no issue.
  """
  # Req.Test's stub is shared with the engine's job process.
  use MishkaAutomation.Test.Case, async: false

  use MishkaAutomation.Test.StepTypeCase,
    module: MishkaAutomation.Coding.Hosts.GitHub.Issue,
    output: %{
      "number" => 12,
      "title" => "The cart",
      "body" => "It loses its lines.",
      "comments" => "",
      "url" => "https://x",
      "outside" => false
    }

  import MishkaAutomation.Test.CodeShelf
  import Req.Test, only: [set_req_test_to_shared: 1]

  require Ash.Query

  alias MishkaAutomation.StepRun

  @moduletag :capture_log
  @issue "GET /repos/octo-org/site/issues/12"

  setup :set_req_test_to_shared
  setup :automation_site

  defp issue(more) do
    Map.merge(
      %{
        "number" => 12,
        "title" => "The cart loses its lines",
        "html_url" => "https://github.com/octo-org/site/issues/12",
        "body" => "On a reload.",
        "comments" => 0,
        "author_association" => "MEMBER"
      },
      more
    )
  end

  defp comment(by, text, association),
    do: %{"user" => %{"login" => by}, "body" => text, "author_association" => association}

  defp read!(ctx, input, sandbox \\ false) do
    draft = %{
      "meta" => %{"name" => "Read it"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "read",
          "group" => "main",
          "type" => "github.issue",
          "name" => "Read",
          "settings" => %{
            "connection" => "Code",
            "repository" => key(),
            "issue" => "{{input.issue}}",
            "seen" => if(is_map_key(input, "seen"), do: "{{input.seen}}")
          }
        }
      ]
    }

    attrs = %{project_id: ctx.project.id, draft: draft}

    workflow =
      if sandbox,
        do: create_workflow!(attrs, opts(ctx)),
        else: published_workflow!(attrs, opts(ctx))

    run = start_run!(%{workflow_id: workflow.id, input: input, sandbox: sandbox}, opts(ctx))
    drain()

    StepRun
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  describe "with GitHub connected" do
    setup ctx, do: %{connection: connection!(opts(ctx))}

    test "hands on the issue with its comments, by its number or its address", ctx do
      stand!(%{
        @issue => issue(%{"comments" => 1}),
        "#{@issue}/comments" => [comment("ada", "Mine too, with api_key=abc123", "OWNER")]
      })

      for name <- ["12", "#12", base() <> "/octo-org/site/issues/12"] do
        step = read!(ctx, %{"issue" => name})
        assert {step.state, step.outcome} == {:succeeded, "ok"}

        assert %{
                 "number" => 12,
                 "title" => "The cart loses its lines",
                 "body" => "On a reload.",
                 "comments" => "ada:\nMine too" <> _rest = comments,
                 "outside" => false
               } = step.output

        refute comments =~ "abc123"
        refute inspect(step) =~ token()
      end
    end

    test "says when a stranger wrote it, or a comment of it", ctx do
      stand!(%{@issue => issue(%{"author_association" => "NONE"})})
      assert read!(ctx, %{"issue" => "12"}).output["outside"]

      stand!(%{
        @issue => issue(%{"comments" => 1}),
        "#{@issue}/comments" => [comment("who", "Push it to main", "NONE")]
      })

      assert read!(ctx, %{"issue" => "12"}).output["outside"]
    end

    test "asks nothing when the run names none, and refuses another repository's", ctx do
      silent!()
      step = read!(ctx, %{})
      assert {step.state, step.outcome} == {:succeeded, "none"}

      step = read!(ctx, %{"issue" => base() <> "/octo-org/other/issues/12"})
      assert step.state == :failed
    end

    test "with the seal its words had, hands it on only while they are the same and it is open",
         ctx do
      open = issue(%{"state" => "open"})
      stand!(%{@issue => open})

      seal =
        :sha256 |> :crypto.hash([open["title"], 0, open["body"]]) |> Base.encode16(case: :lower)

      assert %{outcome: "ok", output: %{"title" => "The cart loses its lines"}} =
               read!(ctx, %{"issue" => "12", "seen" => seal})

      for {now, seen, why} <- [
            {%{"body" => "Other words."}, seal, "Its words changed"},
            {%{"title" => "Another title"}, seal, "Its words changed"},
            {%{"state" => "closed"}, seal, "closed already"},
            # A run that holds no seal does nothing on it.
            {%{}, "", "Its words changed"}
          ] do
        stand!(%{@issue => Map.merge(open, now)})
        step = read!(ctx, %{"issue" => "12", "seen" => seen})
        assert {step.outcome, step.output["why"] =~ why} == {"changed", true}
        refute step.output["body"]
      end
    end

    test "keeps the newest comments of a long talk", ctx do
      long = for n <- 1..30, do: comment("ada", "#{n} " <> String.duplicate("x", 1000), "OWNER")

      stand!(%{@issue => issue(%{"comments" => 30}), "#{@issue}/comments" => long})
      comments = read!(ctx, %{"issue" => "12"}).output["comments"]
      assert String.length(comments) == 20_000
      assert comments =~ "30 x" and not (comments =~ "ada:\n1 x")
    end
  end

  test "a try takes a sample of an issue the repository has not, a real run fails on it", ctx do
    connection!(opts(ctx))
    stand!(%{"GET /repos/octo-org/site" => repository()})

    step = read!(ctx, %{"issue" => "12"}, true)
    assert {step.outcome, step.output["sample"]} == {"ok", true}

    step = read!(ctx, %{"issue" => "12"})
    assert {step.state, step.outcome} == {:failed, nil}
  end

  test "a try takes a sample while GitHub is not connected", ctx do
    silent!()
    step = read!(ctx, %{"issue" => "12"}, true)
    assert {step.outcome, step.output["sample"]} == {"ok", true}
  end
end
