# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Scenarios.PushTest do
  @moduledoc """
  From the checks to the pull request (#40), whole: a person says yes on the card, the machine pushes, and
  the site opens the pull request for the tree it checked. The agent, the runner and GitHub are
  stand-ins; the commits are made with git.
  """
  # The hub counts its calls on a table of the node.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.{StandInAgent, StandInRunner}
  import Req.Test, only: [set_req_test_to_shared: 1]

  require Ash.Query

  alias MishkaAutomation.Coding.{Dispatch, Opening, Order, Push}
  alias MishkaAutomation.Coding.Dispatch.Pushes
  alias MishkaAutomation.Coding.Machines.{Code, Hello}
  alias MishkaAutomation.{CodingTask, ConnectionCall, RunEvent, Wait}
  alias MishkaAutomation.Test.{CodeShelf, HandedIn}

  @moduletag :tmp_dir
  @moduletag :capture_log
  @post "POST /repos/octo-org/site/pulls"

  setup :set_req_test_to_shared
  setup :automation_site

  setup %{tmp_dir: dir} = ctx do
    HandedIn.repository!(dir, %{"lib/feed.ex" => "drafts\n"})
    shelf(dir)
    CodeShelf.connection!(opts(ctx))
    runner = runner!(ctx)

    ctx
    |> agent!(at_once: 1, owner_id: ctx.admin.id)
    |> Map.merge(%{dir: dir, runner: runner})
  end

  # GitHub, with `branches` pushed beside the first one: the name with its commit and its tree.
  defp shelf(dir, branches \\ []) do
    base = HandedIn.base(dir)
    tree = dir |> HandedIn.git!(["rev-parse", base <> "^{tree}"]) |> String.trim()

    pushed =
      for {name, sha, tree} <- [{"main", base, tree} | branches],
          into: %{} do
        commit = %{"sha" => sha, "commit" => %{"tree" => %{"sha" => tree}}}
        path = "GET /repos/octo-org/site/branches/" <> URI.encode_www_form(name)
        {path, CodeShelf.branch(name, %{"commit" => commit})}
      end

    opens = fn %{body: %{"head" => branch}} ->
      {201, CodeShelf.pull(branch, 7, HandedIn.head(dir))}
    end

    %{
      "GET /repos/octo-org/site" => CodeShelf.repository(),
      "GET /repos/octo-org/site/pulls" => [],
      @post => opens
    }
    |> Map.merge(pushed)
    |> CodeShelf.stand!()
  end

  defp draft do
    %{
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
            "repository" => CodeShelf.key()
          }
        },
        %{
          "id" => "open",
          "type" => "github.pull_request",
          "name" => "Open it",
          "group" => "main",
          "settings" => %{
            "connection" => "Code",
            "repository" => CodeShelf.key(),
            "branch" => "{{steps.fix.output.branch}}",
            "tree" => "{{steps.fix.output.tree}}",
            "task" => "{{steps.fix.output.task_id}}",
            "title" => "Guests see no draft",
            "body" => "{{steps.fix.output.answer}}",
            "hours" => 5
          }
        }
      ]
    }
  end

  # A run whose agent handed its work in and whose checks passed: the pull request asks a person.
  defp checked!(ctx) do
    workflow =
      %{project_id: ctx.project.id, draft: draft()}
      |> published_workflow!(opts(ctx))
      |> at_level!(2)

    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()
    %{task_id: id, branch: branch} = take!(ctx.agent)

    ctx.dir
    |> HandedIn.commit!("test: guests see no draft", %{"test/feed_test.exs" => "assert\n"})
    |> HandedIn.commit!("fix: guests see no draft", %{"lib/feed.ex" => "published\n"})

    send_in!(ctx, hand_in!(ctx.agent, id), ctx.dir)
    check!(ctx.runner, ctx.dir)
    drain()

    %{run: run, id: id, branch: branch}
  end

  defp answer!(ctx, run, answer) do
    Wait
    |> Ash.Query.filter(run_id == ^run.id and kind == :decision and state == :open)
    |> Ash.read_one!(opts(ctx))
    |> MishkaAutomation.answer_wait!(Map.merge(%{"note" => "Seen."}, answer), opts(ctx))

    drain()
  end

  defp approved!(ctx) do
    job = checked!(ctx)
    answer!(ctx, job.run, %{"answer" => "approved"})
    job
  end

  defp pushed!(ctx, branch, tree \\ nil),
    do: shelf(ctx.dir, [{branch, HandedIn.head(ctx.dir), tree || HandedIn.tree(ctx.dir)}])

  defp submit!(ctx, id), do: hand_in!(ctx.agent, id)

  defp not_taken(ctx, id),
    do: refused(ctx.agent, "tasks.submit", %{"task_id" => id, "summary" => "Done"})

  defp run_of(ctx, run), do: MishkaAutomation.get_run!(run.id, [load: :ended_on] ++ opts(ctx))
  defp task(ctx, id), do: Ash.get!(CodingTask, id, tenant: ctx.site.id, authorize?: false)
  defp output(run), do: run.data["steps"]["open"]["output"]

  # The hour comes at which the step looks by itself.
  defp looks!(ctx, run, task \\ %{}) do
    if task != %{}, do: ctx |> task(task.id) |> Ash.Seed.update!(Map.delete(task, :id))

    Wait
    |> Ash.Query.filter(run_id == ^run.id and purpose == :outside and state == :open)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
    |> Ash.Seed.update!(%{until: DateTime.add(DateTime.utc_now(), -1)})

    drain(scheduled: true)
  end

  test "after the yes the agent pushes, and the site opens the pull request", ctx do
    %{run: run, id: id, branch: branch} = checked!(ctx)

    assert run_of(ctx, run).state == :waiting
    assert %{state: :done, stage: :review} = task(ctx, id)
    assert %{yours: []} = call!(ctx.agent, "tasks.list")

    answer!(ctx, run, %{"answer" => "approved"})
    assert %{state: :opening, stage: :pull_request, ended_at: nil} = task(ctx, id)
    assert %{yours: [%{task_id: ^id, state: "opening"}]} = call!(ctx.agent, "tasks.list")

    assert %{push: command, next: next} = call!(ctx.agent, "tasks.context", %{"task_id" => id})

    assert command =~
             ~r{\Agit push https://\S+/octo-org/site\.git #{branch}:refs/heads/#{branch}\z}

    assert next =~ "then call tasks.submit"
    refute_received {:asked, @post, _request}

    pushed!(ctx, branch)
    assert %{result: "pushed"} = submit!(ctx, id)
    drain()

    run = run_of(ctx, run)
    assert run.state == :succeeded
    assert %{"number" => 7, "branch" => ^branch, "url" => url} = output(run)
    assert %{state: :done, stage: :pull_request, pull_request: ^url} = task(ctx, id)
    assert_received {:asked, @post, %{body: %{"head" => ^branch, "draft" => true}}}
    refute_received {:asked, @post, _second}
  end

  test "a branch that is not there, or holds something else, opens nothing until it is right",
       ctx do
    %{run: run, id: id, branch: branch} = approved!(ctx)

    assert not_taken(ctx, id) =~ "git push "

    pushed!(ctx, branch, String.duplicate("c", 40))
    assert not_taken(ctx, id) =~ "something else"
    looks!(ctx, run)

    assert run_of(ctx, run).state == :waiting
    assert task(ctx, id).state == :opening
    refute_received {:asked, @post, _request}

    pushed!(ctx, branch)
    assert %{result: "pushed"} = submit!(ctx, id)
    drain()
    assert run_of(ctx, run).state == :succeeded
  end

  test "a branch that is not pushed yet is no fault of the connection; a repository it can't read is",
       ctx do
    %{run: run, branch: branch} = approved!(ctx)

    assert [%{outcome: :answered, status: 404}] =
             ctx
             |> calls()
             |> Enum.filter(&String.ends_with?(&1.path, URI.encode_www_form(branch)))

    assert Enum.all?(calls(ctx), &(&1.outcome == :answered))
    assert failed_lines(ctx) == []

    # The repository is gone meanwhile: that one is said.
    CodeShelf.stand!(%{})
    looks!(ctx, run)
    assert %{outcome: :failed, status: 404} = Enum.find(calls(ctx), &(&1.outcome == :failed))
    assert [line] = failed_lines(ctx)
    assert unmarked(line.message) =~ "gave no good answer: 404"
  end

  defp calls(ctx), do: Ash.read!(ConnectionCall, tenant: ctx.site.id, authorize?: false)

  defp failed_lines(ctx) do
    RunEvent
    |> Ash.Query.filter(kind == "connection_failed")
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  test "a person who refuses stops the task, and nothing is pushed", ctx do
    %{run: run, id: id} = checked!(ctx)
    answer!(ctx, run, %{"answer" => "rejected", "note" => "Not like this."})

    assert run_of(ctx, run).state in [:cancelled, :failed]
    assert %{state: :stopped, stopped_why: why, stopped_by_id: by} = task(ctx, id)
    assert why =~ "refused its pull request"
    assert by == ctx.admin.id
    assert refused(ctx.agent, "tasks.context", %{"task_id" => id}) =~ "Do nothing more"
    refute_received {:asked, @post, _request}
  end

  test "the step looks by itself, so a person may push it", ctx do
    %{run: run, id: id, branch: branch} = approved!(ctx)
    pushed!(ctx, branch)
    looks!(ctx, run)

    assert run_of(ctx, run).state == :succeeded
    assert task(ctx, id).pull_request
  end

  test "it ends on \"late\" when nobody pushed in time", ctx do
    %{run: run, id: id} = approved!(ctx)
    looks!(ctx, run, %{id: id, asked_at: DateTime.add(DateTime.utc_now(), -6, :hour)})

    run = run_of(ctx, run)
    assert run.ended_on == "late"
    assert output(run)["why"] =~ "Nobody pushed"
    assert %{state: :failed, stage: :pull_request, stopped_why: "Nobody" <> _} = task(ctx, id)
  end

  test "a person who stops the task ends it", ctx do
    %{run: run, id: id} = approved!(ctx)

    ctx
    |> task(id)
    |> Ash.Changeset.for_update(:stop, %{why: "Fixed by hand"}, opts(ctx))
    |> Ash.update!()

    drain()

    run = run_of(ctx, run)
    assert run.ended_on == "stopped"
    assert output(run)["why"] == "Fixed by hand"
  end

  test "an agent is not asked to push what came from outside", ctx do
    %{id: id} = approved!(ctx)
    ctx |> task(id) |> Ash.Seed.update!(%{outside: true})

    assert %{next: next} = context = call!(ctx.agent, "tasks.context", %{"task_id" => id})
    assert next =~ "Do not push"
    refute context[:push]
  end

  describe "a machine with a runner" do
    # From the yes on: the machine that did the work has a runner, whose owner lets it push there.
    defp by_runner!(ctx) do
      job = approved!(ctx)
      {:ok, address} = ctx |> task(job.id) |> Opening.address()
      address = String.trim_trailing(address, ".git")
      changed = %{kind: :runner, key_hash: Code.key_hash("a key"), pushes: [address]}
      Map.put(job, :machine, Ash.Seed.update!(ctx.machine, changed))
    end

    defp orders(machine, done \\ []) do
      {:ok, hello} = Hello.builder(%{version: "0.0.1", done: done, pushes: machine.pushes})
      %{work: [], orders: orders} = Dispatch.todo(machine, hello)

      # Read as a runner reads them.
      for order <- orders do
        {:ok, order} = order |> JSON.encode!() |> JSON.decode!() |> Order.builder()
        order
      end
    end

    defp couldnt!(machine, order, why) do
      {:ok, told} =
        order
        |> Map.take([:task, :attempt, :round])
        |> Map.merge(%{kind: "push", ended: "failed", why: why})
        |> Push.Told.builder()

      Pushes.told(machine, told)
    end

    test "is ordered to push what the checks passed on, signed, and the site believes the code host",
         ctx do
      %{run: run, id: id, branch: branch, machine: machine} = by_runner!(ctx)
      tree = HandedIn.tree(ctx.dir)

      assert [%{order: "push", id: order_id, task: ^id, work: work} = order] = orders(machine)
      {public, _private} = Code.signing_pair(machine.key_hash)
      signature = Base.decode64!(work.signature)
      assert :crypto.verify(:eddsa, :none, work.body, signature, [public, :ed25519])

      assert %{
               "kind" => "push",
               "machine" => machine_id,
               "branch" => ^branch,
               "tree" => ^tree,
               "patch" => %{"sha256" => sha256}
             } = JSON.decode!(work.body)

      assert machine_id == machine.id
      assert {:ok, bytes} = Pushes.patch(machine, order)
      assert :sha256 |> :crypto.hash(bytes) |> Base.encode16(case: :lower) == sha256
      assert Pushes.patch(machine, %{order | round: 9}) == :none
      assert Pushes.patch(%{machine | id: Ash.UUID.generate()}, order) == :none

      # It says that it pushed, and nothing is there.
      assert orders(machine, [order_id]) == []
      drain()
      assert %{state: :opening, push: :done} = task(ctx, id)
      refute_received {:asked, @post, _request}
      assert Pushes.patch(machine, order) == :none

      pushed!(ctx, branch)
      looks!(ctx, run)
      assert run_of(ctx, run).state == :succeeded
      assert orders(machine) == []
    end

    test "says why it could not, and pushes once more when a person asks", ctx do
      %{id: id, machine: machine} = by_runner!(ctx)
      assert [%{id: first} = order] = orders(machine)

      couldnt!(machine, order, "This machine may not push to octo-org/site.")
      assert %{push: :failed, push_why: "This machine may not" <> _rest} = task(ctx, id)
      assert orders(machine) == []

      assert {:ok, %{push: nil, push_why: nil}} =
               CodingTask.change(task(ctx, id), :push_again, %{}, ctx.admin)

      assert [%{id: second}] = orders(machine)
      assert second != first

      assert {:error, _nothing_to_ask} =
               CodingTask.change(task(ctx, id), :push_again, %{}, ctx.admin)
    end

    test "is not ordered to push where its owner did not say so, nor work from outside", ctx do
      %{id: id, machine: %{pushes: [address]} = named} = by_runner!(ctx)
      assert orders(%{named | pushes: []}) == []
      assert orders(%{named | pushes: [address <> "-2"]}) == []
      assert [%{task: ^id} = order] = orders(named)
      assert orders(%{named | paused_at: DateTime.utc_now()}) == []

      # The server runner runs the checks of any code, so it never pushes, whatever it says.
      server = %{named | kind: :server}
      assert orders(server) == []
      assert Pushes.patch(server, order) == :none
      assert Pushes.by(%{outside: false, machine: server}, {:ok, address}) == :person

      ctx |> task(id) |> Ash.Seed.update!(%{outside: true})
      assert orders(named) == []
      assert Pushes.patch(named, order) == :none
    end
  end

  test "it takes no task but the one its branch and tree are of", ctx do
    %{run: run, id: id, branch: branch} = checked!(ctx)
    tree = HandedIn.tree(ctx.dir)
    asked = %{task: id, repository: CodeShelf.key(), branch: branch, tree: tree}

    assert {:ok, %{id: ^id}} = Opening.task(asked, run.id, ctx.site.id)
    assert {:error, _other_run} = Opening.task(asked, Ash.UUID.generate(), ctx.site.id)
    assert {:error, _no_task} = Opening.task(%{asked | task: "12"}, run.id, ctx.site.id)

    for wrong <- [%{branch: "main"}, %{tree: String.duplicate("c", 40)}, %{repository: "a/b"}] do
      assert {:error, sentence} = Opening.task(Map.merge(asked, wrong), run.id, ctx.site.id)
      assert sentence =~ "not those the checks passed on"
    end
  end
end
