# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub.OpenWorkTest do
  @moduledoc """
  The step `github.open_work` in the real engine, against answers written from GitHub's docs, not
  recorded (`MishkaAutomation.Test.CodeShelf`): it finds the open issue, pull request or coding task
  about the same thing, reads no more than it says, and writes nothing.
  """
  # Req.Test's stub is shared with the engine's job process.
  use MishkaAutomation.Test.Case, async: false

  use MishkaAutomation.Test.StepTypeCase,
    module: MishkaAutomation.Coding.Hosts.GitHub.OpenWork,
    output: %{
      "count" => 1,
      "found" => [
        %{"kind" => "issue", "number" => 3, "title" => "The cart", "url" => "https://x"}
      ],
      "lines" => "Issue #3: The cart https://x",
      "all" => true
    }

  import MishkaAutomation.Test.CodeShelf
  import Req.Test, only: [set_req_test_to_shared: 1]

  require Ash.Query

  alias MishkaAutomation.{Coding, CodingTask, StepRun}
  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Settings.Installed
  alias MishkaAutomationWeb.Routes

  @moduletag :capture_log
  @issues "GET /repos/octo-org/site/issues"
  @title "The cart loses its lines on a reload"

  setup :set_req_test_to_shared
  setup :automation_site

  defp issue(number, title, more \\ %{}) do
    Map.merge(
      %{
        "number" => number,
        "title" => title,
        "html_url" => "https://github.com/octo-org/site/issues/#{number}",
        "body" => nil
      },
      more
    )
  end

  defp pull_request(number, title, body),
    do: issue(number, title, %{"pull_request" => %{"url" => "https://api"}, "body" => body})

  defp looked!(ctx, input \\ %{}, opts \\ []) do
    draft = %{
      "meta" => %{"name" => "Look first"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "look",
          "group" => "main",
          "type" => "github.open_work",
          "name" => "Look",
          "settings" => %{
            "connection" => "Code",
            "repository" => key(),
            "title" => "{{input.title}}",
            "issue" => "{{input.number}}"
          }
        }
      ]
    }

    actor = Keyword.get(opts, :actor, ctx.admin)
    by = [actor: actor, tenant: ctx.site.id]

    workflow =
      case Keyword.get(opts, :sandbox, false) do
        true -> create_workflow!(%{project_id: ctx.project.id, draft: draft}, by)
        false -> published_workflow!(%{project_id: ctx.project.id, draft: draft}, by)
      end

    input = Map.merge(%{"title" => @title}, input)

    run =
      start_run!(
        %{workflow_id: workflow.id, input: input, sandbox: Keyword.get(opts, :sandbox, false)},
        by
      )

    drain()

    StepRun
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  defp task!(ctx, attrs) do
    [project_id: ctx.project.id, repository: key(), actor: ctx.admin, tenant: ctx.site.id]
    |> Keyword.merge(attrs)
    |> Generator.coding_task()
    |> Generator.generate()
  end

  describe "with GitHub connected" do
    setup ctx, do: %{connection: connection!(opts(ctx))}

    test "finds the issue and the pull request about the same thing, and leaves the issue itself out",
         ctx do
      stand!(%{
        @issues => [
          issue(12, @title),
          issue(3, "Cart loses lines on reload"),
          pull_request(9, "Rewrite the basket", "At last.\n\nFixes #12"),
          pull_request(10, "Other work", "Fixes #120"),
          issue(4, "The menu is too wide")
        ]
      })

      step = looked!(ctx, %{"number" => 12})
      assert {step.state, step.outcome} == {:succeeded, "found"}
      assert step.output["count"] == 2 and step.output["all"]

      assert [
               %{"kind" => "pull_request", "number" => 9},
               %{
                 "kind" => "issue",
                 "number" => 3,
                 "url" => "https://github.com/octo-org/site/issues/3"
               }
             ] = step.output["found"]

      assert step.output["lines"] =~ "Issue #3: Cart loses lines on reload https://github.com/"
      assert_received {:asked, @issues, %{query: %{"state" => "open", "page" => "1"}}}
      refute_received {:asked, _more, _request}
      refute inspect(step) =~ token()
    end

    test "says none when nothing open is like it", ctx do
      stand!(%{@issues => [issue(4, "The menu is too wide")]})
      step = looked!(ctx)
      assert {step.outcome, step.output["count"], step.output["lines"]} == {"none", 0, ""}
    end

    test "finds the site's own task that is not over, by its issue or its title, and no other site's",
         ctx do
      stand!(%{@issues => []})
      for_issue = task!(ctx, number: 12, title: "Something else")
      by_title = task!(ctx, number: nil, title: "Cart loses its lines on reload")
      _elsewhere = task!(ctx, number: 12, repository: "octo-org/other")
      over = task!(ctx, number: 12)
      {:ok, _over} = CodingTask.change(over, :stop, %{why: "No longer"}, ctx.admin)

      other = automation_site(%{})
      _theirs = task!(other, number: 12, title: @title)

      step = looked!(ctx, %{"number" => 12})

      assert Enum.map(step.output["found"], & &1["url"]) ==
               Enum.map([for_issue, by_title], &Routes.coding_job_path(&1.id))
    end

    test "reads no task for a person who may not read them", ctx do
      stand!(%{@issues => []})
      _task = task!(ctx, number: 12)
      assert Ash.count!(CodingTask, tenant: ctx.site.id, authorize?: false) == 1

      writer =
        create_user_with_permissions!(
          [
            "admin:dashboard:automation:workflow",
            "admin:dashboard:automation:workflow:write",
            "admin:dashboard:automation:run",
            "admin:dashboard:automation:run:write",
            "admin:dashboard:automation:connections"
          ],
          site_id: ctx.site.id
        )

      MishkaAutomation.add_member!(
        %{project_id: ctx.project.id, user_id: writer.id, role: :publisher},
        opts(ctx)
      )

      step = looked!(ctx, %{"number" => 12}, actor: writer)
      assert {step.state, step.outcome} == {:succeeded, "none"}
    end

    test "reads three hundred deep, and says when there may be more", ctx do
      stand!(%{
        @issues => fn %{query: %{"page" => page, "per_page" => "100"}} ->
          for n <- 1..100, do: issue(String.to_integer(page) * 1000 + n, "Matter #{page} #{n}")
        end
      })

      step = looked!(ctx)
      assert step.output["all"] == false

      for page <- ~w(1 2 3),
          do: assert_received({:asked, @issues, %{query: %{"page" => ^page}}})

      refute_received {:asked, @issues, %{query: %{"page" => "4"}}}
    end

    test "says what is wrong: words for a number, a refused token, agents switched off", ctx do
      silent!()
      step = looked!(ctx, %{"number" => "the first"})
      assert step.error =~ "given by its number"

      stand!(%{@issues => {401, %{"message" => "Bad credentials"}}})
      assert looked!(ctx).error =~ "GitHub does not take this token"

      {:ok, _off} = Installed.set(ctx.admin, ctx.site.id, Coding.plugin(), false, "Not now")
      silent!()
      assert looked!(ctx).error =~ "switched off"
    end
  end

  test "a try looks for real once GitHub is connected, and takes a sample before", ctx do
    silent!()
    step = looked!(ctx, %{}, sandbox: true)
    assert {step.outcome, step.output["sample"]} == {"found", true}

    connection!(opts(ctx))
    stand!(%{@issues => []})
    assert looked!(ctx, %{}, sandbox: true).outcome == "none"
  end
end
