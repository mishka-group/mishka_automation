# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.WaysTest do
  @moduledoc """
  A group that sends its run several ways at the same time (ADR 0109), in real runs: what its ways wait
  for where they meet, what a failed one does, what a later step reads of each.
  """
  # `plug_in/2` rebuilds a global event.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Test.Work

  @workflow "admin:dashboard:automation:workflow"
  @opened [:mishka_cms, :automation_gate, :opened]

  setup :automation_site

  setup %{site: site, admin: admin, project: project} do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)
    Work.reset()
    publisher = create_user_with_permissions!([@workflow], site_id: site.id)

    MishkaAutomation.add_member!(
      %{project_id: project.id, user_id: publisher.id, role: :publisher},
      actor: admin,
      tenant: site.id
    )

    %{publisher: publisher, opened: watch_telemetry([@opened])}
  end

  defp step(id, group, type, settings),
    do: %{
      "id" => id,
      "group" => group,
      "type" => type,
      "name" => id,
      "settings" => settings,
      "retry" => %{"max_attempts" => 1}
    }

  defp work(id, group), do: step(id, group, "test.work", %{})

  defp log(id, group, message),
    do: step(id, group, "flow.log", %{"level" => "info", "message" => message})

  defp approval(id, group),
    do:
      step(id, group, "approval", %{"prompt" => "This one?", "answered_by" => ["role:publisher"]})

  defp way(from, to), do: %{"from" => from, "to" => to, "kind" => "split"}
  defp pipe(from, to, more \\ %{}), do: Map.merge(%{"from" => from, "to" => to}, more)

  defp group(key, more \\ %{}),
    do: Map.merge(%{"key" => key, "name" => String.capitalize(key)}, more)

  # Read, then two ways: Write and its Check, and Translate alone; both meet at Publish.
  defp meeting(ways \\ %{}, more \\ %{}) do
    Map.merge(
      %{
        "groups" => [
          group("read", %{"rules" => %{"ways" => ways}}),
          group("write"),
          group("check"),
          group("translate"),
          group("publish")
        ],
        "steps" => [
          work("fetch", "read"),
          log("text", "write", "text of {{steps.fetch.output.step}}"),
          log("checked", "check", "checked {{steps.text.output.message}}"),
          log("words", "translate", "words"),
          log(
            "send",
            "publish",
            "{{steps.checked.output.message}} and {{steps.words.output.message}}"
          )
        ],
        "pipes" => [
          way("read", "write"),
          way("read", "translate"),
          pipe("write", "check"),
          pipe("check", "publish"),
          pipe("translate", "publish")
        ]
      },
      more
    )
  end

  defp replaced(draft, step),
    do:
      Map.update!(
        draft,
        "steps",
        &Enum.map(&1, fn old -> if old["id"] == step["id"], do: step, else: old end)
      )

  defp run!(ctx, draft, input \\ %{}) do
    draft =
      Map.merge(%{"meta" => %{"name" => "Ways"}, "triggers" => [%{"type" => "manual"}]}, draft)

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx))
    drain()
    read(ctx, run)
  end

  defp read(ctx, run), do: MishkaAutomation.get_run!(run.id, opts(ctx))

  defp branches(ctx, run) do
    ctx
    |> opts()
    |> MishkaAutomation.list_branches!()
    |> Enum.filter(&(&1.run_id == run.id))
    |> Map.new(&{&1.key, &1.state})
  end

  defp card(ctx, run, step_id) do
    ctx
    |> opts()
    |> MishkaAutomation.list_waits!()
    |> Enum.find(&(&1.run_id == run.id and &1.step_id == step_id))
  end

  defp answer!(ctx, run, step_id, answer) do
    ctx
    |> card(run, step_id)
    |> MishkaAutomation.answer_wait!(%{"answer" => answer}, opts(ctx, ctx.publisher))

    drain()
    read(ctx, run)
  end

  defp said(run, id), do: run.data["steps"][id]["output"]["message"]

  describe "a split group that holds branches of its own" do
    test "a group set to Together ends its own branches first, then starts both ways", ctx do
      draft =
        Map.merge(meeting(), %{
          "groups" => [group("read", %{"mode" => "together"})] ++ tl(meeting()["groups"]),
          "steps" => [work("other", "read") | meeting()["steps"]]
        })

      run = run!(ctx, draft)

      assert run.state == :succeeded
      assert said(run, "send") == "checked text of fetch and words"

      assert branches(ctx, run) == %{
               "other" => :succeeded,
               "fetch" => :succeeded,
               "text" => :succeeded,
               "words" => :succeeded
             }

      %{opened: ref} = ctx
      assert_received {@opened, ^ref, %{total: 2}, %{step_id: "read__together"}}
      assert_received {@opened, ^ref, %{total: 2}, %{step_id: "read__ways__split"}}
    end

    test "a For each ends its items first, and a later step reads their list", ctx do
      draft =
        meeting()
        |> Map.merge(%{
          "groups" =>
            [group("read", %{"mode" => "for_each", "rules" => %{"items" => "input.items"}})] ++
              tl(meeting()["groups"])
        })
        |> replaced(log("text", "write", "{{steps.read__join.output.1.output.item}}"))

      run = run!(ctx, draft, %{"items" => ["a", "b"]})

      assert run.state == :succeeded
      assert said(run, "checked") == "checked b"
    end
  end

  describe "two ways of different lengths" do
    test "run at the same time, and the run goes on once both are done", ctx do
      draft =
        meeting()
        |> replaced(approval("checked", "check"))
        |> replaced(approval("words", "translate"))
        |> replaced(log("send", "publish", "{{steps.text.output.message}}"))

      run = run!(ctx, draft)

      assert run.state == :waiting
      assert card(ctx, run, "checked").state == :open
      assert card(ctx, run, "words").state == :open

      run = answer!(ctx, run, "words", "approved")
      assert run.state == :waiting
      assert branches(ctx, run)["words"] == :succeeded

      run = answer!(ctx, run, "checked", "approved")
      assert run.state == :succeeded
      assert said(run, "send") == "text of fetch"
    end

    test "go on with the first that is done: the other stops and its card closes", ctx do
      draft = replaced(meeting(%{"join" => "count", "count" => 1}), approval("checked", "check"))
      run = run!(ctx, draft)

      assert run.state == :succeeded
      assert said(run, "send") == " and words"
      assert branches(ctx, run)["text"] == :skipped
      assert card(ctx, run, "checked").state == :cancelled
    end

    test "go on once two of three are done", ctx do
      base = meeting(%{"join" => "count", "count" => 2})

      draft =
        base
        |> Map.merge(%{
          "groups" => base["groups"] ++ [group("draw")],
          "steps" => base["steps"] ++ [approval("picture", "draw")],
          "pipes" => base["pipes"] ++ [way("read", "draw"), pipe("draw", "publish")]
        })

      run = run!(ctx, draft)
      assert run.state == :succeeded
      assert said(run, "send") == "checked text of fetch and words"
      assert %{"picture" => :skipped, "words" => :succeeded} = branches(ctx, run)
    end

    test "each end by themselves when they never meet", ctx do
      draft = %{
        meeting()
        | "groups" => Enum.reject(meeting()["groups"], &(&1["key"] == "publish")),
          "steps" => Enum.reject(meeting()["steps"], &(&1["id"] == "send")),
          "pipes" => Enum.reject(meeting()["pipes"], &(&1["to"] == "publish"))
      }

      run = run!(ctx, draft)
      assert run.state == :succeeded
      assert {said(run, "checked"), said(run, "words")} == {"checked text of fetch", "words"}
    end
  end

  describe "a way that fails" do
    defp failing(ways, more) do
      base =
        ways
        |> meeting()
        |> replaced(work("words", "translate"))
        |> replaced(log("send", "publish", "{{steps.checked.output.message}}"))

      Map.merge(base, %{
        "groups" => base["groups"] ++ [group("tell")],
        "steps" => base["steps"] ++ [log("told", "tell", "a way failed")],
        "pipes" => base["pipes"] ++ more
      })
    end

    test "fails the run where the split group has no failure arrow", ctx do
      draft = failing(%{}, []) |> Map.update!("groups", &List.delete_at(&1, -1))
      draft = Map.update!(draft, "steps", &List.delete_at(&1, -1))

      run = run!(ctx, draft, %{"fail_steps" => ["words"]})
      assert run.state == :failed
      assert run.data["steps"]["send"] == nil
    end

    test "takes the failure arrow of the group that split", ctx do
      to_tell = pipe("read", "tell", %{"on" => "error", "kind" => "failure"})
      run = run!(ctx, failing(%{}, [to_tell]), %{"fail_steps" => ["words"]})

      assert run.state == :succeeded
      assert said(run, "told") == "a way failed"
      assert run.data["steps"]["send"] == nil
    end

    test "is carried past when the ways say so", ctx do
      to_tell = pipe("read", "tell", %{"on" => "error", "kind" => "failure"})
      draft = failing(%{"on_failure" => "continue"}, [to_tell])
      run = run!(ctx, draft, %{"fail_steps" => ["words"]})

      assert run.state == :succeeded
      assert said(run, "send") == "checked text of fetch"
      assert run.data["steps"]["told"] == nil
      assert %{"words" => :failed, "text" => :succeeded} = branches(ctx, run)
    end
  end

  describe "inside a way" do
    test "a condition takes one path, and the way ends where no path holds", ctx do
      draft =
        Map.update!(meeting(), "pipes", fn pipes ->
          Enum.map(pipes, fn
            %{"from" => "write", "to" => "check"} = pipe ->
              Map.merge(pipe, %{
                "kind" => "condition",
                "condition" => %{"value" => "input.check", "is" => "eq", "compared_with" => "yes"}
              })

            pipe ->
              pipe
          end)
        end)

      checked = run!(ctx, draft, %{"check" => "yes"})
      assert checked.state == :succeeded
      assert said(checked, "send") == "checked text of fetch and words"

      short = run!(ctx, draft, %{"check" => "no"})
      assert short.state == :succeeded
      assert said(short, "send") == " and words"
    end

    test "a loop goes round in its way alone", ctx do
      back =
        pipe("check", "write", %{
          "kind" => "loop",
          "max_visits" => 2,
          "condition" => %{"value" => "input.again", "is" => "eq", "compared_with" => "yes"}
        })

      draft = Map.update!(meeting(), "pipes", &(&1 ++ [back]))
      run = run!(ctx, replaced(draft, work("text", "write")), %{"again" => "yes"})

      assert run.state == :succeeded

      assert Enum.sort(for {key, 1} <- Work.effects(), do: String.replace(key, run.id, "run")) ==
               ~w(run:fetch:1 run:g1:text:text:1 run:g1:text:text:2)
    end

    test "a group set to Together reads the steps before it in the way", ctx do
      base = meeting()

      draft =
        base
        |> Map.put(
          "groups",
          Enum.map(base["groups"], fn
            %{"key" => "check"} = group -> Map.put(group, "mode", "together")
            group -> group
          end)
        )
        |> Map.update!(
          "steps",
          &(&1 ++ [log("other", "check", "also {{steps.text.output.message}}")])
        )
        |> replaced(
          log(
            "send",
            "publish",
            "{{steps.checked.output.message}}, {{steps.other.output.message}}"
          )
        )

      run = run!(ctx, draft)
      assert run.state == :succeeded
      assert said(run, "send") == "checked text of fetch, also text of fetch"
    end
  end

  test "the page of such a run names every step of it, for a site admin and a master on All sites",
       ctx do
    draft = replaced(meeting(), approval("checked", "check"))
    run = run!(ctx, draft)

    master = create_user_with_permissions!(["admin:dashboard:*"])

    for reader <- [ctx.admin, master] do
      assert {:ok, read} = MishkaAutomationWeb.Run.Page.read(run.id, reader)
      lane = Map.new(MishkaAutomationWeb.Run.Page.lane(read), &{&1.id, &1.state})

      assert %{
               "fetch" => :done,
               "text" => :done,
               "words" => :done,
               "checked" => :wait,
               "send" => :todo
             } = lane
    end
  end
end
