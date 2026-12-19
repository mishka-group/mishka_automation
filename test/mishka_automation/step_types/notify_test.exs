# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypes.NotifyTest do
  @moduledoc """
  "Notify people" (`cms.notify`, #14): a step puts a notification in the bell of the people it
  names, chosen as a card chooses who answers (`user:`, `role:`, `permission:`), on the run's site
  only, its title and text filled from the run; a sandbox run writes it down and tells nobody.
  """
  # The job queue and the telemetry handlers are every test's.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.{Plugins, Run}
  alias MishkaAutomation.StepType.Notify
  alias MishkaCmsCore.Notify.Notification

  setup :automation_site

  defp notify_step(to),
    do: %{
      "id" => "tell",
      "group" => "g",
      "type" => "cms.notify",
      "name" => "Tell",
      "settings" => %{
        "to" => to,
        "title" => "Order {{input.order}} is in",
        "text" => "It costs {{input.total}}."
      }
    }

  defp run!(ctx, steps, attrs) do
    draft = %{
      "meta" => %{"name" => "Tell"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => steps
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(Map.put(attrs, :workflow_id, workflow.id), opts(ctx))
    drain()
    Ash.get!(Run, run.id, opts(ctx))
  end

  defp told(user) do
    Notification
    |> Ash.Query.filter(user_id == ^user.id and type == "automation:step:notify")
    |> Ash.read!(authorize?: false)
  end

  test "is a core step type of the Messages shelf that changes the site" do
    assert {:ok, Notify} = Plugins.fetch(:step_types, "cms.notify")
    assert %{kind: :tool, effect: :undoable, outcomes: ["sent"]} = Plugins.values(Notify)
    assert MishkaAutomation.StepFamily.Messages.member?(Notify.info())
  end

  test "settings name people as a card does, a title and a text" do
    good = %{"to" => ["user:abc", "role:editor"], "title" => " Hi ", "text" => "There"}
    assert {:ok, %{title: "Hi", to: ["user:abc", "role:editor"]}} = Notify.Settings.builder(good)
    assert {:error, _} = Notify.Settings.builder(%{good | "to" => []})
    assert {:error, _} = Notify.Settings.builder(%{good | "to" => ["everyone"]})
    assert {:error, _} = Notify.Settings.builder(Map.delete(good, "title"))
    assert {:error, _} = Notify.Settings.builder(%{good | "title" => String.duplicate("a", 201)})
  end

  test "tells the people it names on the run's site, never a person of another site", ctx do
    ref = watch_telemetry([Notify.sent_event()])
    mate = create_user!(site_id: ctx.site.id, email: "mate@site.test")
    stranger = create_user!(site_id: create_site!().id, email: "stranger@elsewhere.test")

    holder =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"], site_id: ctx.site.id)

    to = [
      "user:" <> mate.id,
      "user:" <> stranger.id,
      "permission:admin:dashboard:automation:workflow"
    ]

    run = run!(ctx, [notify_step(to)], %{input: %{"order" => 42, "total" => "9 EUR"}})

    assert run.state == :succeeded
    assert run.data["steps"]["tell"]["outcome"] == "sent"

    assert run.data["steps"]["tell"]["output"] == %{
             "to" => to,
             "title" => "Order 42 is in",
             "text" => "It costs 9 EUR.",
             "made" => [%{"text" => "A notification was put in the bell: Order 42 is in"}]
           }

    assert [%{title: "Order 42 is in", body: "It costs 9 EUR.", source: "mishka_automation"} = n] =
             told(mate)

    assert n.metadata["run_id"] == run.id
    assert n.actor_id == ctx.admin.id
    assert [_one] = told(holder)
    assert told(stranger) == []

    assert_received {_event, ^ref, %{count: 1}, %{site_id: site_id, run_id: run_id}}
    assert site_id == ctx.site.id and run_id == run.id
  end

  test "a role reaches the run's project members a card's role reaches", ctx do
    member = fn role, may_answer ->
      user = create_user!(site_id: ctx.site.id)

      Ash.Seed.seed!(MishkaAutomation.ProjectMember, %{
        site_id: ctx.site.id,
        project_id: ctx.project.id,
        user_id: user.id,
        role: role,
        may_answer: may_answer
      })

      user
    end

    editor = member.(:editor, true)
    publisher = member.(:publisher, true)
    viewer = member.(:viewer, true)
    quiet = member.(:publisher, false)

    run = run!(ctx, [notify_step(["role:editor"])], %{input: %{"order" => 1, "total" => "1"}})

    assert run.state == :succeeded
    assert [_one] = told(editor)
    assert [_one] = told(publisher)
    assert told(viewer) == []
    assert told(quiet) == []
  end

  test "in the sandbox it is written down and tells nobody", ctx do
    mate = create_user!(site_id: ctx.site.id, email: "mate@site.test")
    to = ["user:" <> mate.id]
    run = run!(ctx, [notify_step(to)], %{sandbox: true, input: %{"order" => 7, "total" => 1}})

    assert run.state == :succeeded
    [step_run] = step_runs(run, opts(ctx))
    assert step_run.recorded

    assert step_run.output["would"] == %{
             "to" => to,
             "title" => "Order 7 is in",
             "text" => "It costs 1."
           }

    assert step_run.output["title"] == "Order 7 is in"
    assert told(mate) == []
  end

  describe "a notify step run again" do
    @tag :capture_log
    test "a job killed after the step ran tells each person once", ctx do
      mate = create_user!(site_id: ctx.site.id, email: "mate@site.test")

      draft = %{
        "meta" => %{"name" => "Tell"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "g", "name" => "g"}],
        "steps" => [notify_step(["user:" <> mate.id])]
      }

      workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
      run = start_run!(%{workflow_id: workflow.id, input: %{"order" => 1}}, opts(ctx))

      :ok = crash_after_step(run, ctx.admin)
      assert told(mate) == []

      drain()

      assert Ash.get!(Run, run.id, opts(ctx)).state == :succeeded
      assert [_once] = told(mate)
    end

    test "its delivery job run again tells nobody twice", ctx do
      ref = watch_telemetry([Notify.sent_event()])
      mate = create_user!(site_id: ctx.site.id, email: "mate@site.test")
      run = run!(ctx, [notify_step(["user:" <> mate.id])], %{input: %{"order" => 2}})

      [effect] =
        MishkaAutomation.Effect
        |> Ash.Query.filter(run_id == ^run.id)
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)

      assert effect.state == :delivered

      again =
        effect
        |> Ash.Changeset.for_update(:deliver, %{},
          actor: ctx.admin,
          context: %{private: %{ash_oban?: true}},
          authorize?: false
        )
        |> Ash.update!()

      assert again.state == :delivered
      assert [_once] = told(mate)
      assert_received {_event, ^ref, %{count: 1}, _meta}
      refute_received {_event, ^ref, %{count: 1}, _meta}
    end
  end
end
