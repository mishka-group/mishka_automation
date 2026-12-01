# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.RunLimitTest do
  @moduledoc """
  How long a run may take: the workflow's own limit, else the site's Automation setting, else the
  app config, else one day; `0` is no limit. Time waiting for a person counts only when the site
  says so: otherwise a card keeps its own expiry and the run's limit moves by the time it waited.
  """
  # The settings cache and the app config are every test's.
  use MishkaAutomation.DataCase, async: false

  import MishkaAutomation.Test.Engine, only: [drain: 0]

  alias MishkaAutomation.Defaults
  alias MishkaAutomation.Repo
  alias MishkaCmsCore.Settings

  @workflow "admin:dashboard:automation:workflow"
  @keys Defaults.setting_keys()

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Time"}, actor: admin, tenant: site.id)
    publisher = create_user_with_permissions!([@workflow], site_id: site.id)

    MishkaAutomation.add_member!(
      %{project_id: project.id, user_id: publisher.id, role: :publisher},
      actor: admin,
      tenant: site.id
    )

    on_exit(fn -> Application.delete_env(:mishka_automation, :runs) end)
    %{site: site, admin: admin, project: project, publisher: publisher}
  end

  defp opts(ctx, actor \\ nil), do: [actor: actor || ctx.admin, tenant: ctx.site.id]

  defp start!(ctx, limits) do
    draft = %{
      "meta" => %{"name" => "Time"},
      "trigger" => %{"type" => "manual"},
      "limits" => limits,
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "ask",
          "group" => "main",
          "type" => "approval",
          "name" => "Ask",
          "settings" => %{"prompt" => "Go?", "answered_by" => ["role:publisher"]}
        }
      ]
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> MishkaAutomation.create_workflow!(opts(ctx))
      |> MishkaAutomation.publish_workflow!(opts(ctx))

    MishkaAutomation.start_run!(%{workflow_id: workflow.id, input: %{}}, opts(ctx))
  end

  defp seconds_left(run), do: DateTime.diff(run.deadline_at, DateTime.utc_now(), :second)

  defp card(ctx, run),
    do:
      ctx
      |> opts()
      |> MishkaAutomation.list_waits!()
      |> Enum.find(&(&1.run_id == run.id))

  defp reload(ctx, run), do: MishkaAutomation.get_run!(run.id, opts(ctx))

  test "the Settings page offers both, under Automation, for every site and each one's own" do
    assert MishkaAutomation.Plugins.AutomationSettings in MishkaAutomation.Application.plugins()

    assert [
             %{key: "automation.runs.max_seconds", type: :integer, scope: :both},
             %{key: "automation.runs.count_waiting", type: :boolean, scope: :both}
           ] = MishkaAutomation.Plugins.AutomationSettings.definitions()

    assert Enum.all?(
             MishkaAutomation.Plugins.AutomationSettings.definitions(),
             &(&1.category == "automation")
           )
  end

  describe "which limit wins" do
    test "one day when nothing says otherwise", ctx do
      assert %{max_seconds: 86_400, count_waiting: false} = Defaults.get(ctx.site.id).runs
      assert seconds_left(start!(ctx, %{})) in 86_390..86_400
    end

    test "the app config over the built-in, the site's setting over the config", ctx do
      Application.put_env(:mishka_automation, :runs, max_seconds: 3600)
      assert Defaults.get(ctx.site.id).runs.max_seconds == 3600

      Settings.put(@keys.max_seconds, 1800, site_id: ctx.site.id)
      assert Defaults.get(ctx.site.id).runs.max_seconds == 1800
      assert Defaults.get(create_site!().id).runs.max_seconds == 3600
      assert seconds_left(start!(ctx, %{})) in 1790..1800
    end

    test "the workflow's own over the site's, and 0 is no limit at every level", ctx do
      Settings.put(@keys.max_seconds, 1800, site_id: ctx.site.id)

      assert seconds_left(start!(ctx, %{"max_run_seconds" => 600})) in 590..600
      assert start!(ctx, %{"max_run_seconds" => 0}).deadline_at == nil

      Settings.put(@keys.max_seconds, 0, site_id: ctx.site.id)
      assert start!(ctx, %{}).deadline_at == nil
      assert Defaults.run_limit(nil, Defaults.get(ctx.site.id)) == nil
    end
  end

  describe "time waiting for a person" do
    test "is left out when the setting is off: the card keeps its own expiry and the limit moves",
         ctx do
      run = start!(ctx, %{"max_run_seconds" => 600})
      drain()
      assert run.waiting_counts == false

      card = card(ctx, run)
      assert DateTime.compare(card.until, run.deadline_at) == :gt

      Repo.query!(
        "UPDATE mishka_automation_waits SET inserted_at = now() - interval '1 hour' WHERE id = $1",
        [Ecto.UUID.dump!(card.id)]
      )

      card = card(ctx, run)

      ref =
        :telemetry_test.attach_event_handlers(self(), [
          [:mishka_cms, :automation_run, :waiting_spared]
        ])

      MishkaAutomation.answer_wait!(card, %{"answer" => "approved"}, opts(ctx, ctx.publisher))

      assert_received {[:mishka_cms, :automation_run, :waiting_spared], ^ref, %{seconds: waited},
                       %{run_id: run_id}}

      assert run_id == run.id
      assert waited in 3599..3610
      assert DateTime.diff(reload(ctx, run).deadline_at, run.deadline_at, :second) in 3599..3610
    end

    test "counts when the site turns the setting on", ctx do
      Settings.put(@keys.count_waiting, true, site_id: ctx.site.id)

      run = start!(ctx, %{"max_run_seconds" => 600})
      drain()
      assert run.waiting_counts == true

      card = card(ctx, run)
      assert DateTime.compare(card.until, run.deadline_at) in [:lt, :eq]

      MishkaAutomation.answer_wait!(card, %{"answer" => "approved"}, opts(ctx, ctx.publisher))
      assert reload(ctx, run).deadline_at == run.deadline_at
    end
  end
end
