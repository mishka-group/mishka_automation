# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.SwitchTest do
  @moduledoc """
  A site's Automation is switched off with a reason, and then nothing starts on it: not by hand,
  not by a trigger. Runs that are going are left alone, and the other sites are not touched.
  """
  # The settings cache and the app config are every test's.
  use MishkaAutomation.DataCase, async: false

  alias MishkaAutomation.Settings.Switch

  setup do
    site = create_site!()
    other = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)
    %{site: site, other: other, admin: admin, project: project}
  end

  defp opts(ctx), do: [actor: ctx.admin, tenant: ctx.site.id]

  defp draft(groups \\ nil) do
    %{
      "meta" => %{"name" => "Ops"},
      "trigger" => %{"type" => "manual"},
      "groups" => groups || [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "wait",
          "group" => (groups && hd(groups)["key"]) || "main",
          "type" => "delay",
          "name" => "Wait",
          "settings" => %{"seconds" => 1}
        }
      ]
    }
  end

  defp published!(ctx, draft \\ draft()) do
    %{project_id: ctx.project.id, draft: draft}
    |> MishkaAutomation.create_workflow!(opts(ctx))
    |> MishkaAutomation.publish_workflow!(opts(ctx))
  end

  describe "the switch" do
    test "off on one site refuses every start there, leaves the other site and the runs going",
         ctx do
      workflow = published!(ctx)
      going = MishkaAutomation.start_run!(%{workflow_id: workflow.id}, opts(ctx))

      ref = :telemetry_test.attach_event_handlers(self(), [Switch.changed_event()])

      assert {:ok, %{"reason" => "Moving the shop"}} =
               Switch.off(ctx.admin, ctx.site.id, " Moving the shop ")

      assert_receive {_event, ^ref, %{}, %{site_id: site_id, on: false}}
      assert site_id == ctx.site.id

      refute Switch.on?(ctx.site.id)
      assert Switch.on?(ctx.other.id)
      assert %{"by" => by, "reason" => "Moving the shop"} = Switch.why(ctx.site.id)
      assert by == to_string(ctx.admin.email)

      assert {:error, error} =
               MishkaAutomation.start_run(%{workflow_id: workflow.id}, opts(ctx))

      assert Exception.message(error) =~ "Automation is switched off on this site"

      assert MishkaAutomation.get_run!(going.id, opts(ctx)).state in [
               :queued,
               :running,
               :succeeded
             ]

      assert :ok = Switch.on(ctx.admin, ctx.site.id)
      assert Switch.on?(ctx.site.id)
      assert Switch.why(ctx.site.id) == nil
      assert {:ok, _run} = MishkaAutomation.start_run(%{workflow_id: workflow.id}, opts(ctx))
    end

    test "needs a reason, and a person without the settings area may not turn it", ctx do
      assert {:error, :reason} = Switch.off(ctx.admin, ctx.site.id, "  ")

      viewer =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      assert {:error, _forbidden} = Switch.off(viewer, ctx.site.id, "No")
      assert Switch.on?(ctx.site.id)

      assert {:error, _forbidden} = Switch.off(ctx.admin, ctx.other.id, "Not mine")
      assert Switch.on?(ctx.other.id)
    end
  end
end
