# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Scenarios.IssueToPrTest do
  @moduledoc """
  The template "Issue to pull request" (#40), whole: made from the gallery, started with an issue or with
  words, worked on by an agent, checked by the site's server, read by a model, and opened as a draft after
  a person's yes. The agent, the runner, the model and GitHub are stand-ins; the commits are made with git.
  """
  # The hub counts its calls on a table of the node.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.{Ready, StandInAgent, StandInRunner}
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.CodingTask
  alias MishkaAutomation.Test.{AI, CodeShelf, HandedIn, UrlToDraft}

  @moduletag :tmp_dir
  @moduletag :capture_log
  @repo "/repos/octo-org/site"
  @post "POST #{@repo}/pulls"
  @title "Guests see drafts in the feed"

  setup :set_req_test_to_shared

  setup %{tmp_dir: dir} do
    ctx = site!()
    HandedIn.repository!(dir, %{"lib/feed.ex" => "drafts\n"})
    CodeShelf.connection!(opts(ctx), %{name: "GitHub"})
    runner = runner!(ctx)

    ctx
    |> Map.merge(agent!(ctx, at_once: 1, owner_id: ctx.admin.id))
    |> Map.merge(%{dir: dir, runner: runner})
  end

  defp branch(name, sha, tree),
    do:
      CodeShelf.branch(name, %{
        "commit" => %{"sha" => sha, "commit" => %{"tree" => %{"sha" => tree}}}
      })

  # GitHub with the issue 12 and its first branch, `more` beside them.
  defp shelf(dir, more \\ %{}, by \\ "MEMBER") do
    base = HandedIn.base(dir)
    tree = dir |> HandedIn.git!(["rev-parse", base <> "^{tree}"]) |> String.trim()

    %{
      "GET #{@repo}" => CodeShelf.repository(),
      "GET #{@repo}/branches/main" => branch("main", base, tree),
      "GET #{@repo}/issues" => [],
      "GET #{@repo}/issues/12" => %{
        "number" => 12,
        "title" => @title,
        "html_url" => "https://github.com/octo-org/site/issues/12",
        "body" => "Open /blog/feed signed out.",
        "comments" => 0,
        "author_association" => by
      },
      "GET #{@repo}/pulls" => [],
      @post => fn %{body: %{"head" => branch}} ->
        {201, CodeShelf.pull(branch, 7, HandedIn.head(dir))}
      end
    }
    |> Map.merge(more)
    |> CodeShelf.stand!()
  end

  defp pushed!(ctx, name) do
    shelf(ctx.dir, %{
      ("GET #{@repo}/branches/" <> URI.encode_www_form(name)) =>
        branch(name, HandedIn.head(ctx.dir), HandedIn.tree(ctx.dir))
    })
  end

  defp made(ctx, answers \\ %{}),
    do:
      made!(
        ctx,
        "issue_to_pr",
        Map.merge(%{"repo" => CodeShelf.key(), "review" => "no"}, answers),
        2
      )

  defp fixed!(dir) do
    dir
    |> HandedIn.commit!("test: guests see no draft", %{"test/feed_test.exs" => "assert\n"})
    |> HandedIn.commit!("fix: guests see no draft", %{"lib/feed.ex" => "published\n"})
  end

  defp checked!(ctx, id, states \\ %{}) do
    send_in!(ctx, hand_in!(ctx.agent, id, %{"answer" => "Guests see no draft now."}), ctx.dir)
    check!(ctx.runner, ctx.dir, states)
    drain()
  end

  defp reload(ctx, run), do: UrlToDraft.reload(ctx, run)

  defp task(ctx, id), do: Ash.get!(CodingTask, id, tenant: ctx.site.id, authorize?: false)

  defp yes!(ctx, run),
    do: UrlToDraft.answer!(ctx, run, %{"answer" => "approved", "note" => "Read."})

  test "an issue becomes a draft pull request that closes it", ctx do
    shelf(ctx.dir)
    run = run!(ctx, made(ctx), %{"issue" => "12"})
    assert run.state == :waiting

    task = take!(ctx.agent)
    assert task.title == @title
    assert task.input.issue == "Open /blog/feed signed out."
    refute task.body =~ "blog/feed", "the issue's words are a value, not the task"

    fixed!(ctx.dir)
    checked!(ctx, task.task_id)
    refute_received {:asked, @post, _request}

    yes!(ctx, run)
    pushed!(ctx, task.branch)
    assert %{result: "pushed"} = hand_in!(ctx.agent, task.task_id)
    drain()

    run = reload(ctx, run)
    assert run.state == :succeeded
    assert %{"number" => 7, "url" => url} = output(run, "open")
    assert %{state: :done, pull_request: ^url} = task(ctx, task.task_id)

    assert_received {:asked, @post,
                     %{body: %{"draft" => true, "title" => @title, "body" => body}}}

    assert body =~ "Guests see no draft now."
    assert body =~ "tests failed on the first commit"
    assert body =~ "#12"
  end

  test "words of a person are work too, with the choices of the start", ctx do
    shelf(ctx.dir)

    run =
      run!(ctx, made(ctx), %{
        "title" => "The feed has no language",
        "text" => "No item of /blog/feed has one.",
        "how" => %{"machine_id" => ctx.machine.id, "rounds" => 1, "budget" => "0.5"}
      })

    assert run.state == :waiting
    task = take!(ctx.agent)

    assert {task.title, task.input.words} ==
             {"The feed has no language", "No item of /blog/feed has one."}

    kept = task(ctx, task.task_id)
    assert {kept.machine_id, kept.rounds, kept.outside} == {ctx.machine.id, 1, false}
    assert Decimal.equal?(kept.budget, "0.5")
    refute_received {:asked, "GET #{@repo}/issues/12", _request}
  end

  test "a start that chooses what a task has not is refused", ctx do
    shelf(ctx.dir)
    workflow = made(ctx)

    for how <- [%{"rounds" => 90}, "codex", %{"machine_id" => "the desk"}] do
      params = %{workflow_id: workflow.id, input: %{"title" => @title, "how" => how}}
      assert {:error, %Ash.Error.Invalid{}} = MishkaAutomation.start_run(params, opts(ctx))
    end

    for how <- [%{"budget" => "lots"}, %{"machine_id" => Ash.UUID.generate()}] do
      run = run!(ctx, workflow, %{"title" => @title, "how" => how})
      assert {how, run.state} == {how, :failed}
    end

    assert Ash.count!(CodingTask, tenant: ctx.site.id, authorize?: false) == 0
  end

  test "a stranger's issue goes to no machine without a strict sandbox, whatever the start says",
       ctx do
    shelf(ctx.dir, %{}, "NONE")
    run = run!(ctx, made(ctx), %{"issue" => "12", "how" => %{"outside" => false}})
    assert run.state == :waiting
    assert [%{outside: true}] = Ash.read!(CodingTask, tenant: ctx.site.id, authorize?: false)
    assert %{ready: []} = call!(ctx.agent, "tasks.list")
  end

  test "open work about the same thing ends it before an agent is asked", ctx do
    same = %{
      "number" => 3,
      "title" => @title,
      "html_url" => "https://github.com/octo-org/site/issues/3"
    }

    shelf(ctx.dir, %{"GET #{@repo}/issues" => [same]})
    run = run!(ctx, made(ctx), %{"issue" => "12"})
    assert run.state == :succeeded
    assert line(run, "say_same") =~ "Issue #3"
    assert Ash.count!(CodingTask, tenant: ctx.site.id, authorize?: false) == 0
  end

  test "checks that fail to the last round end it, with what they said", ctx do
    shelf(ctx.dir)
    run = run!(ctx, made(ctx), %{"issue" => "12", "how" => %{"rounds" => 1}})
    %{task_id: id} = take!(ctx.agent)
    fixed!(ctx.dir)
    checked!(ctx, id, %{"test" => "failed"})
    assert reload(ctx, run).state == :waiting
    assert %{result: "failed", fix_rounds_left: 0} = hand_in!(ctx.agent, id)

    HandedIn.commit!(ctx.dir, "fix: once more", %{"lib/feed.ex" => "only published\n"})
    checked!(ctx, id, %{"test" => "failed"})

    run = reload(ctx, run)
    assert %{state: :failed, stage: :checks} = task(ctx, id)
    assert unmarked(output(run, "fix")["why"]) =~ "It has no fix round left"
    assert line(run, "say_ended") =~ "no fix round left"
    refute_received {:asked, @post, _request}
  end

  test "a person who refuses stops it, and nothing is opened", ctx do
    shelf(ctx.dir)
    run = run!(ctx, made(ctx), %{"issue" => "12"})
    %{task_id: id} = take!(ctx.agent)
    fixed!(ctx.dir)
    checked!(ctx, id)

    UrlToDraft.answer!(ctx, run, %{"answer" => "rejected", "note" => "Not now."})
    assert task(ctx, id).state == :stopped
    refute_received {:asked, @post, _request}
  end

  describe "with a model that reads the change" do
    setup ctx do
      [large | _more] =
        MishkaAutomation.Model
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)
        |> Enum.sort_by(& &1.name)

      [job: "judge", model_id: large.id, actor: ctx.admin, tenant: ctx.site.id]
      |> MishkaAutomation.Dev.Generator.model_job()
      |> MishkaAutomation.Dev.Generator.generate()

      :ok
    end

    test "what it finds goes back to the agent once, on the same branch, and then to the person",
         ctx do
      shelf(ctx.dir)
      run = run!(ctx, made(ctx, %{"review" => "yes"}), %{"issue" => "12"})
      %{task_id: id, branch: branch} = take!(ctx.agent)
      fixed!(ctx.dir)

      answers!(ctx, %{"verdict" => "wrong", "note" => "lib/feed.ex:1 still lists hidden posts."})
      checked!(ctx, id)

      again = call!(ctx.agent, "tasks.claim", %{"task_id" => id})
      assert %{branch: ^branch, messages: [_one]} = again
      assert inspect(again) =~ "still lists hidden posts"
      assert reload(ctx, run).state == :waiting

      HandedIn.commit!(ctx.dir, "fix: hidden posts too", %{"lib/feed.ex" => "published only\n"})
      answers!(ctx, %{"verdict" => "wrong", "note" => "No test for hidden posts."})
      checked!(ctx, id)

      # Its rounds are used up, so a person reads what it found.
      {said, _system} = UrlToDraft.asked(ctx)
      assert said =~ "-drafts"
      card = UrlToDraft.card!(ctx, run)

      assert inspect(card, limit: :infinity, printable_limit: :infinity) =~
               "No test for hidden posts."
    end

    test "a model that refuses stops nothing", ctx do
      shelf(ctx.dir)
      run = run!(ctx, made(ctx, %{"review" => "yes"}), %{"issue" => "12"})
      %{task_id: id} = take!(ctx.agent)
      fixed!(ctx.dir)
      AI.expect_call(ctx.stand_in, :refusal)
      checked!(ctx, id)
      assert %{kind: :decision} = UrlToDraft.card!(ctx, run)
    end
  end
end
