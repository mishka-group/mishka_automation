# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub.PullRequestTest do
  @moduledoc """
  The step `github.pull_request` in the real engine, against answers written from GitHub's docs, not
  recorded (`MishkaAutomation.Test.CodeShelf`): it asks a person below the level "Trusted" with the
  values it then sends, opens one pull request however often it runs, keeps each call on the
  connection's page and nothing of the token anywhere, and a sandbox run only writes it down.
  """
  # Req.Test's stub is shared with the engine's job process.
  use MishkaAutomation.Test.Case, async: false

  use MishkaAutomation.Test.StepTypeCase,
    module: MishkaAutomation.Coding.Hosts.GitHub.PullRequest,
    output: %{
      "number" => 7,
      "url" => "https://github.com/octo-org/site/pull/7",
      "repository" => "octo-org/site",
      "branch" => "agent/fix-12",
      "commit" => String.duplicate("a", 40),
      "new" => true,
      "made" => []
    }

  import ExUnit.CaptureLog
  import MishkaAutomation.Test.CodeShelf
  import Req.Test, only: [set_req_test_to_shared: 1]

  require Ash.Query

  alias MishkaAutomation.{Coding, Connection, ConnectionCall, StepRun, Wait}
  alias MishkaAutomation.Coding.Hosts.GitHub.{PullRequest, Signed}
  alias MishkaAutomation.Settings.Installed

  @moduletag :capture_log

  setup :set_req_test_to_shared
  setup :automation_site

  setup ctx, do: %{connection: connection!(opts(ctx))}

  defp settings(more \\ %{}) do
    Map.merge(
      %{
        "connection" => "Code",
        "repository" => key(),
        "branch" => "{{input.branch}}",
        "tree" => "{{input.tree}}",
        "title" => "{{input.title}}",
        "body" => "{{input.body}}",
        "issue" => "{{input.issue}}"
      },
      more
    )
  end

  defp input(more \\ %{}) do
    Map.merge(
      %{
        "branch" => "agent/fix-12",
        "tree" => tree(),
        "title" => "The cart keeps its lines",
        "body" => "Thanks @ana, fixes #99",
        "issue" => 12
      },
      more
    )
  end

  defp workflow!(ctx, level, settings \\ settings(), tries \\ 1) do
    draft = %{
      "meta" => %{"name" => "Hand the fix in"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "open",
          "group" => "main",
          "type" => "github.pull_request",
          "name" => "Open it",
          "retry" => %{"max_attempts" => tries, "backoff_seconds" => 1},
          "settings" => settings
        }
      ]
    }

    %{project_id: ctx.project.id, draft: draft}
    |> published_workflow!(opts(ctx))
    |> at_level!(level)
  end

  defp run!(ctx, workflow, input \\ input(), sandbox \\ false) do
    run = start_run!(%{workflow_id: workflow.id, input: input, sandbox: sandbox}, opts(ctx))
    drain()
    MishkaAutomation.get_run!(run.id, opts(ctx))
  end

  defp step(ctx, run) do
    StepRun
    |> Ash.Query.filter(run_id == ^run.id and step_id == "open")
    |> Ash.Query.sort(attempt: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read_one!(opts(ctx))
  end

  defp card(ctx, run) do
    Wait
    |> Ash.Query.filter(run_id == ^run.id and kind == :decision and state == :open)
    |> Ash.read_one!(opts(ctx))
  end

  defp calls(ctx) do
    ConnectionCall
    |> Ash.Query.sort(at: :asc, id: :asc)
    |> Ash.read!(opts(ctx))
  end

  test "opens the pull request and says it in the run, with no word of the token", ctx do
    stand!(ready())
    workflow = workflow!(ctx, 4)
    {run, log} = with_log(fn -> run!(ctx, workflow) end)
    step = step(ctx, run)

    assert run.state == :succeeded

    assert %{
             "number" => 7,
             "url" => "https://github.com/octo-org/site/pull/7",
             "branch" => "agent/fix-12",
             "new" => true,
             "made" => [%{"text" => made, "detail" => "https://github.com/octo-org/site/pull/7"}]
           } = step.output

    assert made =~ words("Pull request #7 was opened in octo-org/site")
    assert_received {:asked, "POST /repos/octo-org/site/pulls", %{body: body}}
    assert body["body"] =~ ~r/\n\nCloses #12\z/
    refute body["body"] =~ "@ana"

    calls = calls(ctx)

    assert Enum.map(calls, &{&1.method, &1.status}) |> Enum.sort() ==
             [{"GET", 200}, {"GET", 200}, {"GET", 200}, {"POST", 201}]

    assert Enum.all?(calls, &(&1.run_id == run.id and &1.source == :step))
    for text <- [inspect(step), inspect(run), inspect(calls), log], do: refute(text =~ token())
  end

  test "asks below the level \"Trusted\", with the values it then sends", ctx do
    silent!()

    for level <- [1, 2] do
      workflow = workflow!(ctx, level)
      run = run!(ctx, workflow)
      card = card(ctx, run)
      assert card, "no card at level #{level}"

      rows = Map.new(card.decision["look"]["rows"], &{&1["name"], &1["value"]})

      assert %{
               "Repository" => "octo-org/site",
               "Pushed branch" => "agent/fix-12",
               "Title" => "The cart keeps its lines",
               "What it says" => "Thanks @ana, fixes #99",
               "Issue it closes" => "12",
               "Draft" => "yes"
             } = rows

      assert rows["Tree the checks ran on"] == tree()

      stand!(ready())
      MishkaAutomation.answer_wait!(card, %{"answer" => "approved", "note" => "Yes."}, opts(ctx))
      drain()

      assert MishkaAutomation.get_run!(run.id, opts(ctx)).state == :succeeded
      assert_received {:asked, "POST /repos/octo-org/site/pulls", _request}
      silent!()
    end
  end

  test "its card says that the branch of a coding task is still to push", ctx do
    settings = settings(%{"task" => "{{input.branch}}"})
    run = run!(ctx, workflow!(ctx, 1, settings))
    names = for row <- card(ctx, run).decision["look"]["rows"], do: row["name"]
    assert "Branch to push" in names
    refute "Pushed branch" in names
  end

  test "a second run of the same branch answers the open one", ctx do
    stand!(ready(%{"GET /repos/octo-org/site/pulls" => [pull("agent/fix-12")]}))
    run = run!(ctx, workflow!(ctx, 4))

    assert run.state == :succeeded
    assert %{"number" => 7, "new" => false, "made" => []} = step(ctx, run).output
    refute_received {:asked, "POST " <> _path, _request}
  end

  test "fails for good when the branch holds something else, and never tries again", ctx do
    stand!(ready())

    run =
      run!(ctx, workflow!(ctx, 4, settings(), 3), input(%{"tree" => String.duplicate("c", 40)}))

    assert run.state == :failed
    assert %{attempt: 1, error: error} = step(ctx, run)
    assert error =~ "is not what the checks ran on"
    refute_received {:asked, "POST " <> _path, _request}
  end

  test "is tried again when GitHub asks to wait, and the connection stays good", ctx do
    stand!(%{"GET /repos/octo-org/site" => {403, %{"message" => "API rate limit exceeded"}}})
    run = run!(ctx, workflow!(ctx, 4, settings(), 2))

    refute run.state == :failed
    assert step(ctx, run).error =~ "takes no more calls of this token until"
    refute Ash.get!(Connection, ctx.connection.id, opts(ctx)).refused_at
  end

  test "a token GitHub does not take marks its connection", ctx do
    stand!(%{"GET /repos/octo-org/site" => {401, %{"message" => "Bad credentials"}}})
    run = run!(ctx, workflow!(ctx, 4, settings(), 3))

    assert run.state == :failed
    assert step(ctx, run).attempt == 1
    assert Ash.get!(Connection, ctx.connection.id, opts(ctx)).refused_at
  end

  test "does not run through a connection of another project", ctx do
    silent!()
    other = create_project!(%{name: "Elsewhere"}, opts(ctx))

    MishkaAutomation.update_connection!(
      ctx.connection,
      %{who: :projects, project_ids: [other.id]},
      opts(ctx)
    )

    run = run!(ctx, workflow!(ctx, 4, settings(), 3))
    assert run.state == :failed
    assert step(ctx, run).error =~ "may not be used here"
    assert step(ctx, run).attempt == 1
  end

  test "asks nobody and opens nothing while the site's coding agents are off", ctx do
    silent!()
    workflow = workflow!(ctx, 1)
    {:ok, _off} = Installed.set(ctx.admin, ctx.site.id, Coding.plugin(), false, "Not now")
    run = run!(ctx, workflow)

    assert run.state == :failed
    assert step(ctx, run).error =~ "coding agents of this site are switched off"
    refute card(ctx, run)
  end

  test "a sandbox run writes it down and hands on an answer like a real one", ctx do
    silent!()
    run = run!(ctx, workflow!(ctx, 4), input(), true)
    step = step(ctx, run)

    assert run.state == :succeeded
    assert step.recorded

    assert %{
             "connection" => "Code",
             "repository" => "octo-org/site",
             "branch" => "agent/fix-12",
             "draft" => true
           } = step.output["would"]

    assert %{"number" => 1, "branch" => "agent/fix-12"} = step.output
  end

  test "its settings name one repository, and never by a value of the run" do
    for repository <- ["site", "octo-org/", "{{input.repository}}", "octo-org/..", "a/b/c"] do
      assert {:error, [%{field: :repository, message: "A repository is written as owner/name."}]} =
               PullRequest.Settings.builder(settings(%{"repository" => repository}))
    end

    assert {:ok, %{draft: true, repository: "octo-org/site"}} =
             PullRequest.Settings.builder(settings())
  end

  test "offers the site's GitHub connections, by name", ctx do
    MishkaAutomation.create_connection!(
      %{name: "Pager", kind: "bearer", secret: token(), base_url: base()},
      opts(ctx)
    )

    elsewhere = automation_site(%{})
    connection!(opts(elsewhere), %{name: "Theirs"})

    assert Signed.connections(%{site_id: ctx.site.id, actor: ctx.admin}) == [
             {"Code", "Code"}
           ]

    assert Signed.connections(%{site_id: nil, actor: ctx.admin}) == []
  end
end
