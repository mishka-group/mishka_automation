# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.RunPageTest do
  @moduledoc """
  What One run (#57) reads and does on a run: who may stop it and who stopped it, a failed run
  started again from the step it failed at (the steps before it kept, not run again), the newer
  runs of its workflow, and the lane of its steps.
  """

  # `register!/2` rebuilds a global event.
  use MishkaAutomation.DataCase, async: false

  import MishkaAutomation.Test.Engine, only: [drain: 0]

  alias MishkaAutomation.Resources.Changes.StartFrom
  alias MishkaAutomation.Test.Work
  alias MishkaAutomationWeb.Run.Page
  alias MishkaCmsCore.Test.Installer

  @area "admin:dashboard:automation:workflow"

  setup do
    :ok =
      Installer.register!(
        MishkaAutomation.Test.Plugins.WorkSteps,
        MishkaAutomation.Plugins.event(:step_types)
      )

    Work.reset()
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Pages"}, actor: admin, tenant: site.id)

    members =
      Map.new([:runner, :publisher], fn role ->
        user = create_user_with_permissions!([@area], site_id: site.id)

        MishkaAutomation.add_member!(%{project_id: project.id, user_id: user.id, role: role},
          actor: admin,
          tenant: site.id
        )

        {role, user}
      end)

    %{
      site: site,
      admin: admin,
      project: project,
      runner: members.runner,
      publisher: members.publisher
    }
  end

  defp opts(ctx, actor \\ nil), do: [actor: actor || ctx.admin, tenant: ctx.site.id]

  defp workflow!(ctx, ids, creator \\ nil) do
    steps =
      Enum.map(
        ids,
        &%{
          "id" => &1,
          "type" => "test.work",
          "name" => String.upcase(&1),
          "retry" => %{"max_attempts" => 1}
        }
      )

    pipes =
      steps
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.map(fn [from, to] -> %{"from" => from["id"], "to" => to["id"]} end)

    draft = %{
      "meta" => %{"name" => "Three steps"},
      "trigger" => %{"type" => "manual"},
      "groups" => Enum.map(steps, &%{"key" => &1["id"], "name" => &1["id"]}),
      "steps" => Enum.map(steps, &Map.put(&1, "group", &1["id"])),
      "pipes" => pipes
    }

    %{project_id: ctx.project.id, draft: draft}
    |> MishkaAutomation.create_workflow!(opts(ctx, creator))
    |> MishkaAutomation.publish_workflow!(opts(ctx))
  end

  defp calls(run, step),
    do:
      Enum.count(Work.effects(), fn {key, _n} ->
        String.starts_with?(key, "#{run.id}:#{step}:")
      end)

  describe "stopping a run" do
    test "a runner may not stop it; a publisher may, and the run keeps who stopped it", ctx do
      workflow = workflow!(ctx, ["a"])
      run = MishkaAutomation.start_run!(%{workflow_id: workflow.id}, opts(ctx, ctx.runner))

      assert {:error, %Ash.Error.Forbidden{}} =
               MishkaAutomation.cancel_run(run, %{}, opts(ctx, ctx.runner))

      assert {:ok, stopped} =
               MishkaAutomation.cancel_run(run, %{reason: "Wrong link"}, opts(ctx, ctx.publisher))

      assert stopped.state == :cancelled
      assert stopped.stopped_by_id == ctx.publisher.id
      assert stopped.error == "Wrong link"
    end

    test "the workflow's owner may stop its run without the publisher role", ctx do
      owner = create_user_with_permissions!([@area], site_id: ctx.site.id)

      MishkaAutomation.add_member!(
        %{project_id: ctx.project.id, user_id: owner.id, role: :editor},
        actor: ctx.admin,
        tenant: ctx.site.id
      )

      workflow = workflow!(ctx, ["a"], owner)
      assert workflow.owner_id == owner.id

      run = MishkaAutomation.start_run!(%{workflow_id: workflow.id}, opts(ctx))
      assert {:ok, %{stopped_by_id: id}} = MishkaAutomation.cancel_run(run, %{}, opts(ctx, owner))
      assert id == owner.id
    end
  end

  describe "starting a failed run again from its failed step" do
    test "the steps before it are kept, not run again, and the run finishes from there", ctx do
      workflow = workflow!(ctx, ["a", "b", "c"])

      failed =
        MishkaAutomation.start_run!(
          %{workflow_id: workflow.id, input: %{"fail_once" => ["b"]}},
          opts(ctx)
        )

      drain()
      failed = MishkaAutomation.get_run!(failed.id, opts(ctx))
      assert failed.state == :failed
      assert failed.current_step_id == "b"

      ref = :telemetry_test.attach_event_handlers(self(), [StartFrom.restarted_event()])
      again = MishkaAutomation.start_run_from!(failed.id, opts(ctx, ctx.runner))
      assert_received {_event, ^ref, %{kept: 1}, %{from_run_id: from}}
      assert from == failed.id

      drain()
      again = MishkaAutomation.get_run!(again.id, opts(ctx))

      assert again.state == :succeeded
      assert again.restarted_from_id == failed.id
      assert again.from_step_id == "b"
      assert again.input == failed.input
      assert calls(again, "a") == 0
      assert calls(again, "b") == 1
      assert calls(again, "c") == 1

      {:ok, read} = Page.read(again.id, ctx.admin)
      states = Map.new(Page.lane(read), &{&1.id, &1.state})
      assert states == %{"a" => :kept, "b" => :done, "c" => :done}
      assert Page.kept_count(read) == 1

      lines = MishkaAutomation.run_journal!(again.id, opts(ctx))

      assert Enum.any?(
               lines,
               &(&1.kind == "step_kept" and &1.message =~ "A: kept from the run before")
             )
    end

    test "only a failed run starts again", ctx do
      workflow = workflow!(ctx, ["a"])
      run = MishkaAutomation.start_run!(%{workflow_id: workflow.id}, opts(ctx))
      drain()

      assert {:error, error} = MishkaAutomation.start_run_from(run.id, opts(ctx))
      assert Exception.message(error) =~ "Only a failed run"
    end
  end

  describe "the page's read" do
    test "counts the newer runs of its workflow and names the newest", ctx do
      workflow = workflow!(ctx, ["a"])
      first = MishkaAutomation.start_run!(%{workflow_id: workflow.id}, opts(ctx))
      _second = MishkaAutomation.start_run!(%{workflow_id: workflow.id}, opts(ctx))
      third = MishkaAutomation.start_run!(%{workflow_id: workflow.id}, opts(ctx))

      assert {:ok, %{newer_count: 2, newest_id: newest}} = Page.read(first.id, ctx.admin)
      assert newest == third.id
      assert {:ok, %{newer_count: 0, newest_id: nil}} = Page.read(third.id, ctx.admin)
    end

    test "a person outside the run's project reads nothing", ctx do
      workflow = workflow!(ctx, ["a"])
      run = MishkaAutomation.start_run!(%{workflow_id: workflow.id}, opts(ctx))
      stranger = create_user_with_permissions!([@area], site_id: ctx.site.id)
      other_site = create_user_with_permissions!([@area], site_id: create_site!().id)

      assert {:ok, _run} = Page.read(run.id, ctx.runner)
      assert {:error, :not_found} = Page.read(run.id, stranger)
      assert {:error, :not_found} = Page.read(run.id, other_site)
    end

    test "a stopped run stops its lane at the step it was at; the rest are not reached", ctx do
      workflow = workflow!(ctx, ["a", "b"])
      run = MishkaAutomation.start_run!(%{workflow_id: workflow.id}, opts(ctx))
      MishkaAutomation.cancel_run!(run, %{}, opts(ctx))

      {:ok, read} = Page.read(run.id, ctx.admin)
      assert [%{id: "a", state: a}, %{id: "b", state: :todo}] = Page.lane(read)
      assert a in [:stopped, :todo]
      assert Page.panel(read) == :stopped
    end

    test "a run waiting for its own time shows Waits for its time with its timer; stopped, its step reads Stopped here",
         ctx do
      draft = %{
        "meta" => %{"name" => "Wait a minute"},
        "trigger" => %{"type" => "manual"},
        "groups" => [%{"key" => "main", "name" => "Main"}],
        "steps" => [
          %{
            "id" => "pause",
            "group" => "main",
            "type" => "delay",
            "name" => "Pause",
            "settings" => %{"seconds" => 60}
          }
        ]
      }

      workflow =
        %{project_id: ctx.project.id, draft: draft}
        |> MishkaAutomation.create_workflow!(opts(ctx))
        |> MishkaAutomation.publish_workflow!(opts(ctx))

      run = MishkaAutomation.start_run!(%{workflow_id: workflow.id}, opts(ctx))
      Oban.drain_queue(queue: :automation)

      {:ok, waiting} = Page.read(run.id, ctx.admin)
      assert Page.panel(waiting) == :timer
      assert waiting.shown_state == :timer
      assert %{until: %DateTime{}} = Page.timer(waiting)
      assert [%{id: "pause", state: :wait, meta: "its time"}] = Page.lane(waiting)

      MishkaAutomation.cancel_run!(MishkaAutomation.get_run!(run.id, opts(ctx)), %{}, opts(ctx))
      {:ok, stopped} = Page.read(run.id, ctx.admin)
      assert [%{id: "pause", state: :stopped}] = Page.lane(stopped)
    end

    test "a step inside a for-each group shows its gate's state and counts", ctx do
      draft = %{
        "meta" => %{"name" => "Each"},
        "trigger" => %{"type" => "manual"},
        "groups" => [
          %{
            "key" => "each",
            "name" => "Each",
            "mode" => "for_each",
            "rules" => %{"items" => "input.items", "lane" => "item"}
          }
        ],
        "steps" => [
          %{
            "id" => "get",
            "type" => "test.work",
            "name" => "Get",
            "group" => "each",
            "retry" => %{"max_attempts" => 1}
          }
        ]
      }

      workflow =
        %{project_id: ctx.project.id, draft: draft}
        |> MishkaAutomation.create_workflow!(opts(ctx))
        |> MishkaAutomation.publish_workflow!(opts(ctx))

      run =
        MishkaAutomation.start_run!(
          %{workflow_id: workflow.id, input: %{"items" => [1, 2, 3]}},
          opts(ctx)
        )

      drain()
      {:ok, read} = Page.read(run.id, ctx.admin)
      lane = Page.lane(read)

      assert %{state: :done, meta: "3 of 3 branches"} = Enum.find(lane, &(&1.id == "get"))
      assert Enum.all?(lane, &(&1.state == :done))
    end
  end
end
