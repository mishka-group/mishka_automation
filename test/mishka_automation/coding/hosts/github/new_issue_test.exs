# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub.NewIssueTest do
  @moduledoc """
  The step `github.new_issue` on its own, against answers written from GitHub's docs, not recorded
  (`MishkaAutomation.Test.CodeShelf`): the words it hands on. Its outcomes, the day's limits and the
  template that uses it are in `MishkaAutomation.Scenarios.CheckIssuesTest`.
  """
  # Req.Test's stub is shared with the engine's job process.
  use MishkaAutomation.Test.Case, async: false

  use MishkaAutomation.Test.StepTypeCase,
    module: MishkaAutomation.Coding.Hosts.GitHub.NewIssue,
    output: %{
      "number" => 12,
      "title" => "The cart",
      "text" => "On a reload.",
      "cut" => false,
      "by" => "mallory",
      "url" => "https://x",
      "pull" => false,
      "seal" => "abc"
    }

  import MishkaAutomation.Test.CodeShelf
  import Req.Test, only: [set_req_test_to_shared: 1]

  require Ash.Query

  alias MishkaAutomation.StepRun

  @moduletag :capture_log
  @repo "/repos/octo-org/site"

  setup :set_req_test_to_shared
  setup :automation_site

  setup ctx do
    draft = %{
      "meta" => %{"name" => "Look"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "look",
          "group" => "main",
          "type" => "github.new_issue",
          "name" => "Look",
          "settings" => %{"connection" => "Code", "repository" => key(), "letters" => 200}
        }
      ]
    }

    connection!(opts(ctx))
    %{workflow: published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))}
  end

  # The step after GitHub answered with `more` of the issue 12; `may` is what the writer may do there.
  defp look!(ctx, more, may \\ "read") do
    stand!(%{
      "GET #{@repo}/collaborators/mallory/permission" => may,
      "GET #{@repo}/issues/12" =>
        Map.merge(
          %{
            "number" => 12,
            "title" => "The cart",
            "body" => "On a reload.",
            "state" => "open",
            "html_url" => "https://github.com/octo-org/site/issues/12",
            "user" => %{"login" => "mallory", "type" => "User"}
          },
          more
        )
    })

    event = %{
      "action" => "opened",
      "repository" => %{"full_name" => String.upcase(key())},
      "issue" => %{"number" => 12, "title" => "Other words", "body" => "Not read"}
    }

    run = start_run!(%{workflow_id: ctx.workflow.id, input: event}, opts(ctx))
    drain()

    StepRun
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  defp may(permission), do: %{"permission" => permission}

  test "hands on GitHub's words without the letters nobody sees, cut, with a seal of the whole",
       ctx do
    hidden = "On\u200B a\u202E reload." <> <<0xE0041::utf8>>
    step = look!(ctx, %{"body" => hidden}, may("read"))
    assert step.outcome == "check"
    assert %{"title" => "The cart", "cut" => false, "by" => "mallory"} = step.output
    refute step.output["text"] =~ ~r/[\x{200B}\x{202E}\x{E0041}]/u

    long = String.duplicate("x", 250)
    first = look!(ctx, %{"body" => long}, may("read")).output
    assert {first["text"], first["cut"]} == {String.duplicate("x", 200), true}

    # What changed after the letters the step hands on changes the seal, and a label does not.
    assert look!(ctx, %{"body" => long <> "y"}, may("read")).output["seal"] != first["seal"]
    same = look!(ctx, %{"body" => long, "labels" => [%{"name" => "bug"}]}, may("read"))
    assert same.output["seal"] == first["seal"]
  end

  test "an issue with no text is looked at as it is", ctx do
    assert %{outcome: "check", output: %{"text" => ""}} =
             look!(ctx, %{"body" => nil}, may("read"))
  end

  test "who may write there is known, and an answer of GitHub that fails lets nobody through",
       ctx do
    assert look!(ctx, %{}, may("write")).outcome == "known"
    assert look!(ctx, %{}, may("admin")).outcome == "known"

    step = look!(ctx, %{}, {500, %{"message" => "Not now"}})
    assert step.outcome not in ["known", "check"]
  end
end
