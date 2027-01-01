# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.WorkflowPageTest do
  @moduledoc """
  What One workflow (#56) keeps on a workflow: its own settings and their ranges, its run limit
  (the one the builder sets too, the workflow's winning over the site's), a copy, when it may be
  deleted, and its level history.
  """
  use MishkaAutomation.Test.Case, async: true

  require Ash.Query

  alias MishkaAutomation.{Repo, Scope}
  alias MishkaAutomation.Resources.Validations.MayDelete
  alias MishkaCmsCore.Localized

  @area "admin:dashboard:automation:workflow"

  @draft %{
    "meta" => %{"name" => "Digest"},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [
      %{
        "id" => "fetch",
        "group" => "main",
        "type" => "http",
        "name" => "Fetch",
        "settings" => %{"url" => "https://example.com"}
      }
    ]
  }

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    publisher = create_user_with_permissions!([@area], site_id: site.id)
    editor = create_user_with_permissions!([@area], site_id: site.id)
    project = create_project!(%{name: "Content"}, actor: admin, tenant: site.id)

    for {user, role} <- [{publisher, :publisher}, {editor, :editor}] do
      MishkaAutomation.add_member!(%{project_id: project.id, user_id: user.id, role: role},
        actor: admin,
        tenant: site.id
      )
    end

    workflow =
      create_workflow!(
        %{
          name: "Digest",
          project_id: project.id,
          level: 2,
          description: "Sends the digest.",
          trigger_type: "manual",
          card_wait: "4h",
          card_then: "owner"
        },
        actor: publisher,
        tenant: site.id
      )

    %{site: site, admin: admin, publisher: publisher, editor: editor, workflow: workflow}
  end

  describe "its settings" do
    test "the New workflow form's card answers are its own settings", ctx do
      assert ctx.workflow.card_wait_hours == 4
      assert ctx.workflow.card_then == :owner
      assert ctx.workflow.max_parallel_runs == 5
      assert ctx.workflow.keep_days == 90
      refute get_in(ctx.workflow.draft, ["metadata", "cards"])
    end

    test "a card wait left to the site is empty, and a set one goes back to the site's", ctx do
      plain =
        create_workflow!(
          %{
            name: "Plain",
            project_id: ctx.workflow.project_id,
            trigger_type: "manual",
            card_wait: ""
          },
          opts(ctx, ctx.publisher)
        )

      assert plain.card_wait_hours == nil

      back =
        MishkaAutomation.update_workflow_settings!(
          ctx.workflow,
          %{card_wait_hours: nil},
          opts(ctx, ctx.publisher)
        )

      assert back.card_wait_hours == nil
    end

    test "are saved with its name and sentence, which its draft follows", ctx do
      assert {:ok, saved} =
               MishkaAutomation.update_workflow_settings(
                 ctx.workflow,
                 %{
                   name: "Morning digest",
                   description: "Sends the morning digest.",
                   card_wait_hours: 72,
                   remind_after_minutes: 0,
                   max_parallel_runs: 1,
                   step_retries: 0,
                   keep_days: 365,
                   tell_owner: :email,
                   max_run_seconds: 600
                 },
                 opts(ctx, ctx.publisher)
               )

      assert saved.name == "Morning digest"
      assert saved.draft["meta"]["name"] == "Morning digest"
      assert saved.draft["meta"]["description"] == "Sends the morning digest."

      assert {saved.card_wait_hours, saved.remind_after_minutes, saved.max_parallel_runs} ==
               {72, 0, 1}

      assert {saved.step_retries, saved.keep_days, saved.tell_owner} == {0, 365, :email}
      assert saved.max_run_seconds == 600
      assert saved.draft["steps"] == ctx.workflow.draft["steps"]
    end

    test "When a step fails gives its tries to every step that sets none, when published", ctx do
      steps = [
        hd(@draft["steps"]),
        %{
          "id" => "pause",
          "group" => "main",
          "type" => "delay",
          "name" => "Pause",
          "settings" => %{"seconds" => 1},
          "retry" => %{"max_attempts" => 2}
        }
      ]

      opts = opts(ctx, ctx.publisher)

      workflow =
        create_workflow!(
          %{
            name: "Tries",
            project_id: ctx.workflow.project_id,
            draft: %{@draft | "steps" => steps}
          },
          opts
        )
        |> MishkaAutomation.update_workflow_settings!(%{step_retries: 5}, opts)
        |> MishkaAutomation.publish_workflow!(opts)

      tries = fn steps -> Map.new(steps, &{&1["id"], get_in(&1, ["retry", "max_attempts"])}) end
      version = MishkaAutomation.get_version!(workflow.live_version_id, opts)

      assert tries.(version.definition["steps"]) == %{"fetch" => 6, "pause" => 2}
      assert tries.(workflow.draft["steps"]) == %{"fetch" => nil, "pause" => 2}

      again =
        workflow
        |> MishkaAutomation.update_workflow_settings!(%{step_retries: 0}, opts)
        |> MishkaAutomation.publish_workflow!(opts)

      version = MishkaAutomation.get_version!(again.live_version_id, opts)
      assert tries.(version.definition["steps"]) == %{"fetch" => 1, "pause" => 2}
    end

    test "each is refused outside the choices the page offers, and nothing is saved", ctx do
      for {field, value} <- [
            card_wait_hours: 5,
            remind_after_minutes: 7,
            max_parallel_runs: 3,
            step_retries: 1,
            keep_days: 10,
            max_run_seconds: 3_000_000
          ] do
        assert {:error, error} =
                 MishkaAutomation.update_workflow_settings(
                   ctx.workflow,
                   %{field => value},
                   opts(ctx, ctx.publisher)
                 ),
               "#{field}"

        assert Enum.any?(error.errors, &(&1.field == field)), "#{field}"
      end

      assert {:error, _} =
               MishkaAutomation.update_workflow_settings(
                 ctx.workflow,
                 %{name: "  "},
                 opts(ctx, ctx.publisher)
               )

      assert MishkaAutomation.get_workflow!(ctx.workflow.id, opts(ctx, ctx.publisher)).card_wait_hours ==
               4
    end

    test "only a publisher of its project saves them", ctx do
      assert {:error, %Ash.Error.Forbidden{}} =
               MishkaAutomation.update_workflow_settings(
                 ctx.workflow,
                 %{keep_days: 30},
                 opts(ctx, ctx.editor)
               )
    end
  end

  describe "its owner" do
    test "a master gives it to anyone of its site or to a master, never to another site's person",
         ctx do
      master = MishkaCmsCore.Test.Admin.create_admin("chief@example.com")
      outsider = create_user!(site_id: ctx.site.id, email: "outsider@site.test")
      chief = create_user!(email: "other-master@example.com")
      stranger = create_user!(site_id: create_site!().id, email: "stranger@elsewhere.test")

      for owner <- [outsider, chief] do
        assert {:ok, %{owner_id: owner_id}} =
                 MishkaAutomation.update_workflow_settings(
                   ctx.workflow,
                   %{owner_id: owner.id},
                   opts(ctx, master)
                 )

        assert owner_id == owner.id
      end

      assert {:error, %{errors: [%{field: :owner_id}]}} =
               MishkaAutomation.update_workflow_settings(
                 ctx.workflow,
                 %{owner_id: stranger.id},
                 opts(ctx, master)
               )

      assert {:error, %{errors: [%{field: :owner_id}]}} =
               MishkaAutomation.update_workflow_settings(
                 ctx.workflow,
                 %{owner_id: outsider.id},
                 opts(ctx, ctx.publisher)
               )
    end
  end

  describe "its run limit" do
    test "the builder's and the settings' are one value, and a draft no longer carries it", ctx do
      draft = Map.put(@draft, "limits", %{"max_run_seconds" => 120, "level" => 2})
      {:ok, saved} = MishkaAutomation.save_draft(ctx.workflow, draft, opts(ctx, ctx.publisher))

      assert saved.max_run_seconds == 120
      refute Map.has_key?(saved.draft["limits"], "max_run_seconds")

      assert MishkaAutomationWeb.Builder.Document.with_run_limit(saved)["limits"][
               "max_run_seconds"
             ] == 120

      {:ok, saved} =
        MishkaAutomation.update_workflow_settings(
          saved,
          %{max_run_seconds: 0},
          opts(ctx, ctx.publisher)
        )

      assert MishkaAutomationWeb.Builder.Document.with_run_limit(saved)["limits"][
               "max_run_seconds"
             ] == 0

      {:ok, kept} = MishkaAutomation.save_draft(saved, @draft, opts(ctx, ctx.publisher))
      assert kept.max_run_seconds == 0
    end

    test "a run takes the workflow's own limit when it is shorter, and the site's when it sets none",
         ctx do
      {:ok, workflow} =
        MishkaAutomation.save_draft(ctx.workflow, @draft, opts(ctx, ctx.publisher))

      run = start_run!(%{workflow_id: workflow.id, sandbox: true}, opts(ctx, ctx.publisher))
      assert_in_delta DateTime.diff(run.deadline_at, DateTime.utc_now()), 86_400, 5

      {:ok, workflow} =
        MishkaAutomation.update_workflow_settings(
          workflow,
          %{max_run_seconds: 600},
          opts(ctx, ctx.publisher)
        )

      run = start_run!(%{workflow_id: workflow.id, sandbox: true}, opts(ctx, ctx.publisher))
      assert_in_delta DateTime.diff(run.deadline_at, DateTime.utc_now()), 600, 5

      {:ok, workflow} =
        MishkaAutomation.update_workflow_settings(
          workflow,
          %{max_run_seconds: 0},
          opts(ctx, ctx.publisher)
        )

      run = start_run!(%{workflow_id: workflow.id, sandbox: true}, opts(ctx, ctx.publisher))
      assert_in_delta DateTime.diff(run.deadline_at, DateTime.utc_now()), 86_400, 5
    end
  end

  describe "a copy" do
    test "is a draft at level 1 with its steps, trigger, owner and settings", ctx do
      {:ok, workflow} =
        MishkaAutomation.save_draft(ctx.workflow, @draft, opts(ctx, ctx.publisher))

      {:ok, workflow} =
        MishkaAutomation.update_workflow_settings(
          workflow,
          %{keep_days: 30},
          opts(ctx, ctx.publisher)
        )

      assert {:ok, copy} =
               MishkaAutomation.duplicate_workflow(workflow.id, %{}, opts(ctx, ctx.editor))

      assert copy.id != workflow.id
      assert unmarked(copy.name) == workflow.name <> " (copy)"
      assert {copy.state, copy.level} == {:draft, 1}
      assert copy.project_id == workflow.project_id
      assert copy.owner_id == workflow.owner_id
      assert copy.keep_days == 30
      assert copy.card_wait_hours == 4
      assert copy.draft["steps"] == workflow.draft["steps"]
      assert copy.draft["triggers"] == workflow.draft["triggers"]
    end

    test "of a workflow the person may not see is refused", ctx do
      other = create_site!()
      stranger = create_user_with_permissions!([@area], site_id: other.id)

      assert {:error, _} =
               MishkaAutomation.duplicate_workflow(ctx.workflow.id, %{},
                 actor: stranger,
                 tenant: other.id
               )
    end
  end

  describe "deleting it" do
    test "works at once when it never ran", ctx do
      assert :ok = MishkaAutomation.destroy_workflow(ctx.workflow, opts(ctx, ctx.publisher))
    end

    test "with runs, only once it has been archived for 90 days", ctx do
      {:ok, workflow} =
        MishkaAutomation.save_draft(ctx.workflow, @draft, opts(ctx, ctx.publisher))

      start_run!(%{workflow_id: workflow.id, sandbox: true}, opts(ctx, ctx.publisher))

      assert {:error, error} =
               MishkaAutomation.destroy_workflow(workflow, opts(ctx, ctx.publisher))

      assert Exception.message(error) =~ "archived first"

      {:ok, archived} =
        MishkaAutomation.archive_workflow(workflow, %{reason: "Old"}, opts(ctx, ctx.publisher))

      assert {:error, _} = MishkaAutomation.destroy_workflow(archived, opts(ctx, ctx.publisher))

      long_ago = DateTime.add(DateTime.utc_now(), -91, :day)

      Repo.query!(
        "UPDATE mishka_automation_workflows SET archived_at = $1 WHERE id = $2",
        [long_ago, Ecto.UUID.dump!(archived.id)]
      )

      archived = MishkaAutomation.get_workflow!(archived.id, opts(ctx, ctx.publisher))
      assert :ok = MishkaAutomation.destroy_workflow(archived, opts(ctx, ctx.publisher))
    end

    test "inside the wait it says how many runs and the day it can be deleted", ctx do
      archived = archived_with_runs!(ctx, 2, 3)
      until = archived.archived_at |> DateTime.add(90, :day) |> Localized.date(:MMMd)

      assert {:error, error} =
               MishkaAutomation.destroy_workflow(archived, opts(ctx, ctx.publisher))

      assert unmarked(Exception.message(error)) =~ "It has 2 runs. It can be deleted on #{until}."

      loaded = Ash.load!(archived, :run_count, opts(ctx, ctx.admin))
      assert {:error, refused} = MayDelete.check(loaded, ctx.publisher)
      assert unmarked(refused[:message]) =~ "It has 2 runs."
    end

    test "a master deletes an archived one at once, with its runs", ctx do
      archived = archived_with_runs!(ctx, 2, 0)
      master = create_user_with_permissions!(["admin:dashboard:automation:*"])

      assert :ok = MayDelete.check(archived, master)
      assert :ok = Scope.destroy(archived, :destroy, master)

      assert {:error, _gone} = MishkaAutomation.get_workflow(archived.id, opts(ctx, ctx.admin))
      assert [] = runs_of(archived)
    end

    test "a master still archives one with runs first", ctx do
      {:ok, workflow} = MishkaAutomation.save_draft(ctx.workflow, @draft, opts(ctx, ctx.admin))
      start_run!(%{workflow_id: workflow.id, sandbox: true}, opts(ctx, ctx.admin))
      master = create_user_with_permissions!(["admin:dashboard:automation:*"])

      assert {:error, error} = Scope.destroy(workflow, :destroy, master)
      assert Exception.message(error) =~ "archived first"
    end

    test "a site's admin who asks for the master's delete is refused, and nothing goes", ctx do
      archived = archived_with_runs!(ctx, 1, 0)

      for opts <- [[actor: ctx.admin], [actor: ctx.admin, tenant: ctx.site.id]] do
        assert {:error, _refused} =
                 archived
                 |> Ash.Changeset.for_destroy(:master_destroy, %{}, opts)
                 |> Ash.destroy()
      end

      assert {:error, _waits} =
               MishkaAutomation.destroy_workflow(archived, opts(ctx, ctx.publisher))

      assert {:ok, _kept} = MishkaAutomation.get_workflow(archived.id, opts(ctx, ctx.admin))
      assert [_run] = runs_of(archived)
    end

    test "a full admin of the site and a master acting in it delete an archived one at once",
         ctx do
      archived = archived_with_runs!(ctx, 1, 0)
      assert :ok = MayDelete.check(archived, ctx.admin)
      refute MayDelete.check(archived, ctx.publisher) == :ok
      assert :ok = MishkaAutomation.destroy_workflow(archived, opts(ctx, ctx.admin))
      assert [] = runs_of(archived)

      ctx =
        Map.put(
          ctx,
          :workflow,
          create_workflow!(
            %{project_id: ctx.workflow.project_id, name: "Next"},
            opts(ctx, ctx.admin)
          )
        )

      again = archived_with_runs!(ctx, 1, 0)
      master = create_user_with_permissions!(["admin:dashboard:*"])
      acting = MishkaCmsCore.Accounts.AdminSite.acting(master, ctx.site.id)

      assert :ok = MayDelete.check(again, acting)
      assert :ok = MishkaAutomation.destroy_workflow(again, actor: acting, tenant: ctx.site.id)
      assert [] = runs_of(again)
    end
  end

  # An archived workflow with `runs` sandbox runs, archived `days_ago` days ago.
  defp archived_with_runs!(ctx, runs, days_ago) do
    {:ok, workflow} = MishkaAutomation.save_draft(ctx.workflow, @draft, opts(ctx, ctx.admin))

    for _run <- 1..runs,
        do: start_run!(%{workflow_id: workflow.id, sandbox: true}, opts(ctx, ctx.admin))

    {:ok, archived} =
      MishkaAutomation.archive_workflow(workflow, %{reason: "Old"}, opts(ctx, ctx.admin))

    Repo.query!(
      "UPDATE mishka_automation_workflows SET archived_at = $1 WHERE id = $2",
      [DateTime.add(DateTime.utc_now(), -days_ago, :day), Ecto.UUID.dump!(archived.id)]
    )

    MishkaAutomation.get_workflow!(archived.id, [load: [:run_count]] ++ opts(ctx, ctx.admin))
  end

  defp runs_of(workflow) do
    MishkaAutomation.Run
    |> Ash.Query.filter(workflow_id == ^workflow.id)
    |> Ash.read!(tenant: workflow.site_id, authorize?: false)
  end

  describe "its level history" do
    test "keeps the level it was made at and each lowering, with why and who", ctx do
      {:ok, _lower} =
        MishkaAutomation.lower_workflow_level(
          ctx.workflow,
          1,
          "A check failed",
          opts(ctx, ctx.publisher)
        )

      assert [lowered, made] =
               MishkaAutomation.level_history!(ctx.workflow.id, opts(ctx, ctx.publisher))

      assert {made.from, made.level, made.by_id} == {nil, 2, ctx.publisher.id}
      assert {lowered.from, lowered.level} == {2, 1}
      assert lowered.reason == "A check failed"
      assert lowered.by_id == ctx.publisher.id
    end

    test "is written only by its workflow's own action, never by a person", ctx do
      for person <- [ctx.admin, ctx.publisher] do
        assert {:error, %Ash.Error.Forbidden{}} =
                 Ash.create(
                   MishkaAutomation.LevelChange,
                   %{workflow_id: ctx.workflow.id, level: 4, from: 2, by_id: person.id},
                   [action: :record] ++ opts(ctx, person)
                 )
      end

      assert [_made] = MishkaAutomation.level_history!(ctx.workflow.id, opts(ctx, ctx.publisher))
    end

    test "a lowering that changes nothing adds nothing", ctx do
      {:ok, low} =
        MishkaAutomation.lower_workflow_level(ctx.workflow, 1, "Why", opts(ctx, ctx.publisher))

      {:ok, _same} =
        MishkaAutomation.lower_workflow_level(low, 1, "Again", opts(ctx, ctx.publisher))

      assert length(MishkaAutomation.level_history!(ctx.workflow.id, opts(ctx, ctx.publisher))) ==
               2
    end
  end
end
