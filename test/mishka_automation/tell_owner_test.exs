# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.TellOwnerTest do
  @moduledoc """
  A failed run and a held run tell the workflow's owner (`MishkaAutomation.Resources.Notifiers.TellOwner`):
  one bell notification a run, with a link to the run, never twice when the engine fails it again;
  an email too when the workflow's "Tell the owner" says so; nothing for a run that ended well, one a
  person stopped, a sandbox run, or a workflow with no owner.
  """
  # The test step type is plugged into the node's `automation:steps` event.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.Resources.Notifiers.TellOwner
  alias MishkaAutomation.Run
  alias MishkaCmsCore.Mail.Delivery
  alias MishkaCmsCore.Notify.Notification

  setup :automation_site

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)
    MishkaAutomation.Test.Work.reset()
  end

  defp workflow!(ctx, steps \\ [work("a")]) do
    draft = %{
      "meta" => %{"name" => "Nightly digest"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => Enum.map(steps, &%{"key" => &1["id"], "name" => &1["id"]}),
      "steps" => Enum.map(steps, &Map.put(&1, "group", &1["id"]))
    }

    published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
  end

  defp work(id),
    do: %{
      "id" => id,
      "type" => "test.work",
      "name" => "Work " <> id,
      "retry" => %{"max_attempts" => 1}
    }

  defp ran!(ctx, workflow, input \\ %{}, extra \\ %{}) do
    run = start_run!(Map.merge(%{workflow_id: workflow.id, input: input}, extra), opts(ctx))
    drain()
    MishkaAutomation.get_run!(run.id, opts(ctx))
  end

  defp told(ctx, type) do
    Notification
    |> Ash.Query.filter(user_id == ^ctx.admin.id and type == ^type)
    |> Ash.read!(authorize?: false, tenant: ctx.site.id)
  end

  defp run_path(id), do: MishkaAutomationWeb.Routes.run_path(id)

  defp emails(ctx) do
    Delivery
    |> Ash.Query.filter(purpose in ["automation_run_failed", "automation_run_held"])
    |> Ash.read!(authorize?: false, tenant: ctx.site.id)
  end

  test "a failed run puts one notification in its owner's bell, with a link to the run", ctx do
    ref = watch_telemetry([TellOwner.told_event()])
    run = ran!(ctx, workflow!(ctx), %{"fail_steps" => ["a"]})
    assert run.state == :failed

    assert [notice] = told(ctx, "automation:run:failed")
    assert notice.link == MishkaAutomationWeb.Routes.run_path(run.id)
    assert notice.severity == :error
    assert notice.body =~ "Nightly digest"
    assert notice.body =~ "#{run.number}"
    assert notice.metadata["run_id"] == run.id

    run_id = run.id

    assert_received {[:mishka_cms, :automation_run, :owner_told], ^ref, %{count: 1},
                     %{run_id: ^run_id, kind: :failed, email: false}}

    assert emails(ctx) == []
  end

  test "a run the engine fails again tells its owner nothing more", ctx do
    run = ran!(ctx, workflow!(ctx), %{"fail_steps" => ["a"]})
    assert [_once] = told(ctx, "automation:run:failed")

    assert {:error, %{errors: [%Ash.Error.Changes.StaleRecord{}]}} =
             run
             |> Ash.Changeset.for_update(:fail, %{error: "The job failed for good."},
               tenant: ctx.site.id,
               context: %{private: %{ash_oban?: true}},
               authorize?: false
             )
             |> Ash.update()

    drain()

    assert [_still_once] = told(ctx, "automation:run:failed")
  end

  test "a workflow set to tell by email sends its owner an email too", ctx do
    workflow = ctx |> workflow!() |> Ash.Seed.update!(%{tell_owner: :email})
    run = ran!(ctx, workflow, %{"fail_steps" => ["a"]})

    assert [_notice] = told(ctx, "automation:run:failed")
    assert [email] = emails(ctx)
    assert email.purpose == "automation_run_failed"
    assert email.recipient == to_string(ctx.admin.email)
    assert {email.about_resource, email.about_id} == {to_string(MishkaAutomation.Run), run.id}
  end

  test "a run held for a free slot tells its owner once that it waits its turn", ctx do
    workflow = ctx |> workflow!() |> Ash.Seed.update!(%{max_parallel_runs: 1})

    first = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    held = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    assert {first.state, held.state} == {:queued, :held}

    assert [notice] = told(ctx, "automation:run:held")
    assert notice.link == MishkaAutomationWeb.Routes.run_path(held.id)
    assert notice.severity == :warn
    assert told(ctx, "automation:run:failed") == []
  end

  test "runs held one after another tell their owner once, and again after the queue cleared",
       ctx do
    workflow = ctx |> workflow!() |> Ash.Seed.update!(%{max_parallel_runs: 1})
    by_hand = fn -> start_run!(%{workflow_id: workflow.id}, opts(ctx)) end

    going = by_hand.()
    [first_held | _later] = held = [by_hand.(), by_hand.(), by_hand.()]
    assert Enum.map(held, & &1.state) == [:held, :held, :held]

    assert [notice] = told(ctx, "automation:run:held")
    assert notice.link == run_path(first_held.id)

    roomy = Ash.Seed.update!(workflow, %{max_parallel_runs: 10})
    MishkaAutomation.cancel_run!(going, opts(ctx))
    drain()

    assert Run
           |> Ash.Query.filter(workflow_id == ^workflow.id and state == :held)
           |> Ash.exists?(tenant: ctx.site.id, authorize?: false) == false

    Ash.Seed.update!(roomy, %{max_parallel_runs: 1})
    _going_again = by_hand.()
    held_again = by_hand.()
    assert held_again.state == :held

    links = ctx |> told("automation:run:held") |> Enum.map(& &1.link) |> Enum.sort()
    assert links == Enum.sort(Enum.map([first_held, held_again], &run_path(&1.id)))
  end

  test "fires held one after another tell their owner once", ctx do
    workflow = ctx |> workflow!() |> Ash.Seed.update!(%{max_parallel_runs: 1})
    [row] = MishkaAutomation.list_triggers!(workflow.id, opts(ctx))

    fired =
      for id <- ~w(a b c d) do
        {:ok, signal} =
          MishkaAutomation.fire_trigger(row, %{event_id: id},
            tenant: ctx.site.id,
            context: %{private: %{ash_oban?: true}}
          )

        signal.outcome
      end

    assert fired == [:started, :queued, :queued, :queued]
    assert [_once] = told(ctx, "automation:run:held")
  end

  test "a run that ended well, one a person stopped and a sandbox run tell nobody", ctx do
    workflow = workflow!(ctx)

    assert ran!(ctx, workflow).state == :succeeded

    stopped = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    MishkaAutomation.cancel_run!(stopped, %{reason: "Not now"}, opts(ctx))

    sandbox = %{sandbox: true, stand_ins: %{"a" => %{"outcome" => "error"}}}
    assert ran!(ctx, workflow, %{}, sandbox).state == :failed

    assert told(ctx, "automation:run:failed") == []
    assert told(ctx, "automation:run:held") == []
  end

  test "a failed run of a workflow with no owner tells nobody", ctx do
    workflow = ctx |> workflow!() |> Ash.Seed.update!(%{owner_id: nil})
    assert ran!(ctx, workflow, %{"fail_steps" => ["a"]}).state == :failed

    assert Notification
           |> Ash.Query.filter(type == "automation:run:failed")
           |> Ash.read!(authorize?: false, tenant: ctx.site.id) == []
  end
end
