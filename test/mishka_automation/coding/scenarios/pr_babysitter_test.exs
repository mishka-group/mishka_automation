# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Scenarios.PrBabysitterTest do
  @moduledoc """
  The template "Pull request babysitter" (#40), whole: a webhook of GitHub starts it, a fix is made by an
  agent from the pull request's own branch, checked, and opened into that branch after a person's yes; a
  question gets an answer. The agent, the runner, the model and GitHub are stand-ins; the commits are made
  with git. GitHub's answers are written from its docs, not recorded.
  """
  # The hub counts its calls on a table of the node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.{Ready, StandInAgent, StandInRunner}
  import MishkaCmsCore.Test.Admin
  import Req.Test, only: [set_req_test_to_shared: 1]

  require Ash.Query

  alias MishkaAutomation.{CodingTask, Run, Wait}
  alias MishkaAutomation.Test.{CodeShelf, HandedIn, UrlToDraft}

  @moduletag :tmp_dir
  @moduletag :capture_log
  @repo "/repos/octo-org/site"
  @post "POST #{@repo}/pulls"
  @say "POST #{@repo}/issues/12/comments"
  @branch "feature/price"

  setup :serve_localhost!
  setup :set_req_test_to_shared

  setup %{tmp_dir: dir, site: site} do
    may = ["admin:dashboard:automation:*"]
    admin = create_user_with_permissions!(may, site_id: site.id)

    ctx =
      %{site: site, admin: admin, project: create_project!(actor: admin, tenant: site.id)}
      |> Map.merge(UrlToDraft.models!(site, admin))

    HandedIn.repository!(dir, %{"lib/price.ex" => "trunc\n"})
    CodeShelf.connection!(opts(ctx), %{name: "GitHub"})
    # What is checked is work from outside: an ordinary sandbox gets none of it.
    runner = runner!(ctx, ["container", "gvisor"])

    ctx
    |> Map.merge(agent!(ctx, owner_id: ctx.admin.id))
    |> Map.merge(%{dir: dir, runner: runner})
  end

  # GitHub with the pull request 12 of a branch of the repository, and one comment on it by ada, who may `right`.
  defp shelf(ctx, more \\ %{}, right \\ "write") do
    base = HandedIn.base(ctx.dir)
    pull = @branch |> CodeShelf.pull(12, base) |> Map.merge(%{"title" => "Prices with cents"})

    %{
      "GET #{@repo}" => CodeShelf.repository(),
      "GET #{@repo}/branches/feature%2Fprice" => branch(@branch, base, CodeShelf.tree()),
      "GET #{@repo}/pulls/12" =>
        Map.merge(pull, %{"body" => "Shows cents.", "base" => %{"ref" => "main"}}),
      "GET #{@repo}/issues/comments/1" => %{
        "html_url" => "https://github.com/octo-org/site/pull/12#issuecomment-1",
        "issue_url" => "https://api.github.com#{@repo}/issues/12",
        "user" => %{"login" => "ada", "type" => "User"},
        "body" => "Please round the price up."
      },
      "GET #{@repo}/collaborators/ada/permission" => %{"permission" => right},
      "GET #{@repo}/pulls" => [],
      @post => fn %{body: %{"head" => name}} ->
        {201, CodeShelf.pull(name, 13, HandedIn.head(ctx.dir))}
      end,
      @say => {201, %{"id" => 2}}
    }
    |> Map.merge(more)
    |> CodeShelf.stand!()
  end

  defp branch(name, sha, tree),
    do:
      CodeShelf.branch(name, %{
        "commit" => %{"sha" => sha, "commit" => %{"tree" => %{"sha" => tree}}}
      })

  # The hour comes at which the step looks for the branch by itself.
  defp looks!(ctx, run) do
    Wait
    |> Ash.Query.filter(run_id == ^run.id and purpose == :outside and state == :open)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
    |> Ash.Seed.update!(%{until: DateTime.add(DateTime.utc_now(), -1)})

    drain(scheduled: true)
  end

  defp comment,
    do: %{
      "action" => "created",
      "issue" => %{"number" => 12, "pull_request" => %{"url" => "x"}},
      "comment" => %{"id" => 1, "body" => "What the call says is not read."}
    }

  # The template made at `level`, and its run after GitHub called its own address with `sent`.
  defp called!(ctx, sent, level \\ 2) do
    workflow = made!(ctx, "pr_babysitter", %{"repo" => CodeShelf.key()}, level)

    trigger =
      MishkaAutomation.add_trigger!(
        %{workflow_id: workflow.id, type: "webhook", settings: %{"verify" => "address"}},
        opts(ctx)
      )

    called =
      build_conn_for_host()
      |> put_req_header("content-type", "application/json")
      |> post(
        "/webhooks/automation/#{trigger.id}/#{trigger.__metadata__.secret}",
        JSON.encode!(sent)
      )

    assert %{"result" => "started"} = json_response(called, 202)
    drain()

    assert [run] =
             Run
             |> Ash.Query.filter(workflow_id == ^workflow.id)
             |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    run
  end

  defp sorted!(ctx, key),
    do: answers!(ctx, %{"label" => key, "why" => "It says so.", "confidence" => 90})

  defp reload(ctx, run), do: UrlToDraft.reload(ctx, run)
  defp tasks(ctx), do: Ash.read!(CodingTask, tenant: ctx.site.id, authorize?: false)

  test "a colleague's comment waits for a strict sandbox, and a person may give that one task to a machine",
       ctx do
    shelf(ctx)
    sorted!(ctx, "change")
    run = called!(ctx, comment())
    assert run.state == :waiting

    assert [%{outside: true, vouched_at: nil} = task] = tasks(ctx)
    assert task.base == HandedIn.base(ctx.dir)
    assert task.input["news"] == "Please round the price up."
    refute task.body =~ "round the price"
    assert %{ready: []} = call!(ctx.agent, "tasks.list")

    {:ok, _given} = CodingTask.change(task, :give, %{machine_id: ctx.machine.id}, ctx.admin)
    %{task_id: id, branch: branch} = take!(ctx.agent)

    ctx.dir
    |> HandedIn.commit!("test: prices round up", %{"test/price_test.exs" => "assert\n"})
    |> HandedIn.commit!("fix: prices round up", %{"lib/price.ex" => "ceil\n"})

    send_in!(ctx, hand_in!(ctx.agent, id, %{"answer" => "Prices round up."}), ctx.dir)
    check!(ctx.runner, ctx.dir)
    drain()
    refute_received {:asked, @post, _request}

    UrlToDraft.answer!(ctx, run, %{"answer" => "approved", "note" => "Read."})

    # Its work is from outside, so a person pushes it.
    shelf(ctx, %{
      ("GET #{@repo}/branches/" <> URI.encode_www_form(branch)) =>
        branch(branch, HandedIn.head(ctx.dir), HandedIn.tree(ctx.dir))
    })

    looks!(ctx, run)

    run = reload(ctx, run)
    assert run.state == :succeeded

    assert_received {:asked, @post,
                     %{body: %{"base" => @branch, "head" => ^branch, "body" => body}}}

    assert body =~ "Prices round up."
    assert body =~ "issuecomment-1"
  end

  test "a question gets an answer, once a person read it", ctx do
    shelf(ctx, %{
      "GET #{@repo}/pulls/12" => fn %{headers: headers} ->
        CodeShelf.pull(@branch, 12, HandedIn.base(ctx.dir))
        |> Map.merge(%{
          "title" => "Prices with cents",
          "body" => headers["accept"],
          "base" => %{"ref" => "main"}
        })
      end
    })

    sorted!(ctx, "question")
    answers!(ctx, "It cuts the cents off.")
    run = called!(ctx, comment(), 4)
    refute_received {:asked, @say, _before_a_person_read_it}
    run = UrlToDraft.answer!(ctx, run, %{"answer" => "approved"})
    assert run.state == :succeeded

    assert_received {:asked, @say, %{body: %{"body" => said}}}
    assert said =~ "It cuts the cents off."
    assert said =~ "<!-- mishka-automation -->"
    assert tasks(ctx) == []
  end

  test "who may not write to the repository starts nothing, whatever the comment says", ctx do
    shelf(ctx, %{}, "read")
    run = called!(ctx, comment())
    assert run.state == :succeeded
    assert line(run, "say_other") =~ "may not write to the repository"
    assert tasks(ctx) == []
    refute_received {:ai_stand_in, _port, _seen}
  end

  test "praise ends on a line", ctx do
    shelf(ctx)
    sorted!(ctx, "neither")
    run = called!(ctx, comment())
    assert line(run, "say_other") =~ "Nothing was done."
    assert tasks(ctx) == []
  end

  test "a workflow of GitHub Actions that failed goes to an agent, with its jobs", ctx do
    shelf(ctx, %{
      "GET #{@repo}/actions/runs/5" => %{
        "html_url" => "https://github.com/octo-org/site/actions/runs/5",
        "head_sha" => HandedIn.base(ctx.dir),
        "conclusion" => "failure",
        "name" => "CI",
        "pull_requests" => [%{"number" => 12}]
      },
      "GET #{@repo}/actions/runs/5/jobs" => %{
        "jobs" => [
          %{
            "name" => "test",
            "conclusion" => "failure",
            "steps" => [%{"name" => "mix test", "conclusion" => "failure"}]
          }
        ]
      }
    })

    run = called!(ctx, %{"action" => "completed", "workflow_run" => %{"id" => 5}})
    assert run.state == :waiting
    assert [%{outside: true, input: %{"news" => "CI\ntest: mix test"}}] = tasks(ctx)
  end
end
