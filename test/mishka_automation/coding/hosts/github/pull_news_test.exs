# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub.PullNewsTest do
  @moduledoc """
  The step `github.pull_news` on its own, against answers written from GitHub's docs, not recorded
  (`MishkaAutomation.Test.CodeShelf`): what is news, what is none and why. The template that uses it is in
  `MishkaAutomation.Coding.Scenarios.PrBabysitterTest`.
  """
  # Req.Test's stub is shared with the engine's job process.
  use MishkaAutomation.Test.Case, async: false

  use MishkaAutomation.Test.StepTypeCase,
    module: MishkaAutomation.Coding.Hosts.GitHub.PullNews,
    output: %{"number" => 12, "title" => "The cart", "branch" => "feature/cart", "text" => "Why?"}

  import MishkaAutomation.Test.CodeShelf
  import Req.Test, only: [set_req_test_to_shared: 1]

  require Ash.Query

  alias MishkaAutomation.StepRun

  doctest MishkaAutomation.Coding.Hosts.GitHub.PullNews

  @moduletag :capture_log
  @repo "/repos/octo-org/site"
  @talk %{"action" => "created", "issue" => %{"pull_request" => %{}}, "comment" => %{"id" => 1}}
  @line %{"action" => "created", "pull_request" => %{}, "comment" => %{"id" => 1}}
  @ci %{"action" => "completed", "workflow_run" => %{"id" => 5}}

  setup :set_req_test_to_shared
  setup :automation_site

  defp shelf(more \\ %{}) do
    stand!(
      Map.merge(
        %{
          "GET #{@repo}" => repository(),
          "GET #{@repo}/pulls/12" => pull_of(%{}),
          "GET #{@repo}/issues/comments/1" => said(%{}),
          "GET #{@repo}/pulls/comments/1" =>
            said(%{
              "pull_request_url" => "https://api.github.com#{@repo}/pulls/12",
              "path" => "lib/cart.ex",
              "line" => 7
            }),
          "GET #{@repo}/collaborators/ada/permission" => %{"permission" => "write"},
          "GET #{@repo}/pulls" => [],
          "GET #{@repo}/actions/runs/5" => ran(%{}),
          "GET #{@repo}/actions/runs/5/jobs" => %{
            "jobs" => [
              %{"name" => "lint", "conclusion" => "success"},
              %{"name" => "test", "conclusion" => "failure", "steps" => []}
            ]
          }
        },
        more
      )
    )
  end

  defp pull_of(more, branch \\ "feature/cart"),
    do:
      branch
      |> pull(12)
      |> Map.merge(%{"title" => "The cart", "body" => nil, "base" => %{"ref" => "main"}})
      |> Map.merge(more)

  defp said(more),
    do:
      Map.merge(
        %{
          "html_url" => "https://github.com/octo-org/site/pull/12#1",
          "issue_url" => "https://api.github.com#{@repo}/issues/12",
          "user" => %{"login" => "ada", "type" => "User"},
          "body" => "Why a list, with api_key=abc123?"
        },
        more
      )

  defp ran(more),
    do:
      Map.merge(
        %{
          "html_url" => "https://github.com/octo-org/site/actions/runs/5",
          "head_sha" => sha(),
          "conclusion" => "failure",
          "name" => "CI",
          "pull_requests" => [%{"number" => 12}]
        },
        more
      )

  defp look!(ctx, event, sandbox \\ false) do
    draft = %{
      "meta" => %{"name" => "Look"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "news",
          "group" => "main",
          "type" => "github.pull_news",
          "name" => "Look",
          "settings" => %{"connection" => "Code", "repository" => key(), "event" => "{{input}}"}
        }
      ]
    }

    attrs = %{project_id: ctx.project.id, draft: draft}

    workflow =
      if sandbox,
        do: create_workflow!(attrs, opts(ctx)),
        else: published_workflow!(attrs, opts(ctx))

    run = start_run!(%{workflow_id: workflow.id, input: event, sandbox: sandbox}, opts(ctx))
    drain()

    StepRun
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  describe "with GitHub connected" do
    setup ctx, do: %{connection: connection!(opts(ctx))}

    test "a comment in the talk and one at a line, read from GitHub", ctx do
      shelf()
      step = look!(ctx, @talk)
      assert {step.state, step.outcome} == {:succeeded, "comment"}

      assert %{
               "number" => 12,
               "title" => "The cart",
               "branch" => "feature/cart",
               "base" => "main",
               "by" => "ada",
               "text" => "Why a list" <> _rest
             } = step.output

      refute inspect(step) =~ "abc123"
      refute inspect(step) =~ token()
      assert look!(ctx, @line).output["place"] == "lib/cart.ex:7"
    end

    test "jobs that failed on its last commit", ctx do
      shelf()
      step = look!(ctx, @ci)
      assert {step.outcome, step.output["text"]} == {"failed", "CI\ntest"}
    end

    test "nothing is done for what nobody may ask for, and it says why", ctx do
      talk = "GET #{@repo}/issues/comments/1"
      pull = "GET #{@repo}/pulls/12"
      run = "GET #{@repo}/actions/runs/5"
      ours = "auto/12-cart-3f9a1c"
      copy = %{"head" => %{"ref" => "x", "sha" => sha(), "repo" => %{"full_name" => "who/site"}}}

      for {event, more, why} <- [
            {@talk, %{"GET #{@repo}/collaborators/ada/permission" => %{"permission" => "read"}},
             "may not write"},
            {@talk, %{"GET #{@repo}/collaborators/ada/permission" => {404, %{}}},
             "may not write"},
            {@talk, %{talk => said(%{"user" => %{"login" => "b", "type" => "Bot"}})}, "A bot"},
            {@talk, %{talk => said(%{"user" => nil})}, "A bot"},
            {@talk, %{talk => said(%{"body" => "Hi <!-- mishka-automation -->"})}, "itself"},
            {@talk, %{pull => pull_of(%{"state" => "closed"})}, "closed"},
            {@talk, %{pull => pull_of(copy)}, "copy of the repository"},
            {@ci, %{pull => pull_of(copy)}, "copy of the repository"},
            {@ci, %{run => ran(%{"conclusion" => "success"})}, "did not fail"},
            {@ci, %{run => ran(%{"pull_requests" => []})}, "no pull request"},
            {@ci, %{run => ran(%{"head_sha" => String.duplicate("c", 40)})}, "Newer commits"},
            {@ci, %{pull => pull_of(%{"base" => %{"ref" => "feature/cart"}}, ours)},
             "a fix itself"},
            {@ci,
             %{
               "GET #{@repo}/pulls" => [
                 ours |> pull(13) |> Map.put("base", %{"ref" => "feature/cart"})
               ]
             }, "waits already: #13"},
            {%{"action" => "deleted", "comment" => %{"id" => 1}}, %{}, "tells of no comment"}
          ] do
        shelf(more)
        step = look!(ctx, event)
        assert {why, step.outcome} == {why, "none"}
        assert unmarked(step.output["why"]) =~ why
      end
    end

    test "a failure on a branch of this site that goes into the first one is news", ctx do
      shelf(%{"GET #{@repo}/pulls/12" => pull_of(%{}, "auto/12-cart-3f9a1c")})
      assert look!(ctx, @ci).outcome == "failed"
    end
  end

  test "a try takes a sample of a comment the repository has not", ctx do
    connection!(opts(ctx))
    stand!(%{"GET /repos/octo-org/site" => repository()})
    step = look!(ctx, @talk, true)
    assert {step.outcome, step.output["sample"]} == {"comment", true}
  end

  test "a try takes a sample while GitHub is not connected", ctx do
    silent!()
    step = look!(ctx, @talk, true)
    assert {step.outcome, step.output["sample"]} == {"comment", true}
  end
end
