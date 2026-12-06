# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.CardLimitRow do
  @moduledoc false
  def call(%{rows: rows} = data) do
    row = %{
      name: "test_extension.card_hours",
      key: "automation.test_extension.card_hours",
      type: :integer,
      label: "A decision card ends after",
      unit: "hours",
      scale: 3600,
      min: 1,
      max: 720,
      default: 24,
      order: 40
    }

    {:reply, %{data | rows: rows ++ [row, %{name: "broken"}, %{row | key: "blog.x", name: "x"}]}}
  end
end

defmodule MishkaAutomation.SiteLimitsTest do
  @moduledoc """
  A site's limits: each checked against its range, saved as the person who changed them, read by
  the engine for that site only, and put back to the defaults. Another extension adds its own row.
  A published draft keeps only what a person typed, so a site's run limit holds for it.
  """
  # The settings cache and the app config are every test's; a plugin row rebuilds a global event.
  use MishkaAutomation.DataCase, async: false

  alias MishkaAutomation.Settings.Defaults

  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaCmsCore.Test.Installer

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

  describe "the limits" do
    test "every value is checked against its range, and a refused save keeps nothing", ctx do
      rows = SiteLimits.rows(ctx.site.id)

      assert {:error, refused} =
               SiteLimits.save(ctx.admin, ctx.site.id, rows, %{
                 "longest_run" => "a",
                 "loop_items" => 0,
                 "journal_days" => "30"
               })

      assert refused["longest_run"] == "A whole number is needed."
      assert refused["loop_items"] =~ "Between 1 and"
      refute Map.has_key?(refused, "journal_days")
      assert SiteLimits.journal_days(ctx.site.id) == 90
    end

    test "a saved limit is what the engine reads for that site only, and the defaults come back",
         ctx do
      rows = SiteLimits.rows(ctx.site.id)
      ref = :telemetry_test.attach_event_handlers(self(), [SiteLimits.saved_event()])

      assert {:ok, _values} =
               SiteLimits.save(ctx.admin, ctx.site.id, rows, %{
                 "longest_run" => "2",
                 "count_waiting" => true,
                 "loop_items" => "50",
                 "journal_days" => 30
               })

      assert_receive {_event, ^ref, %{rows: 4}, %{outcome: :saved}}

      assert %{runs: %{max_seconds: 7200, count_waiting: true}, groups: %{max_items: 50}} =
               Defaults.get(ctx.site.id)

      assert %{runs: %{max_seconds: 86_400}, groups: %{max_items: 1000}} =
               Defaults.get(ctx.other.id)

      assert %{"longest_run" => 2, "count_waiting" => true, "loop_items" => 50} =
               SiteLimits.values(rows, ctx.site.id)

      assert {:ok, _same} = SiteLimits.save(ctx.admin, ctx.site.id, rows, %{"longest_run" => 2})
      assert_receive {_event, ^ref, %{rows: 0}, %{outcome: :saved}}

      assert :ok = SiteLimits.reset(ctx.admin, ctx.site.id, rows)
      assert %{runs: %{max_seconds: 86_400, count_waiting: false}} = Defaults.get(ctx.site.id)
      assert SiteLimits.journal_days(ctx.site.id) == 90
    end

    test "a site's items in one loop fill a group that sets none when it is published", ctx do
      rows = SiteLimits.rows(ctx.site.id)
      {:ok, _} = SiteLimits.save(ctx.admin, ctx.site.id, rows, %{"loop_items" => 7})

      group = %{
        "key" => "each",
        "name" => "Each",
        "mode" => "for_each",
        "rules" => %{"items" => "input.items"}
      }

      workflow = published!(ctx, draft([group]))
      version = MishkaAutomation.get_version!(workflow.live_version_id, opts(ctx))
      join = Enum.find(version.definition["steps"], &(&1["type"] == "join"))

      assert join["settings"]["max_items"] == 7
    end

    @tag :capture_log
    test "another extension adds its row; a malformed one or one outside automation. is dropped",
         ctx do
      Installer.register!(MishkaAutomation.Test.CardLimitRow, SiteLimits.event())

      names = ctx.site.id |> SiteLimits.rows() |> Enum.map(& &1.name)

      assert names == [
               "longest_run",
               "count_waiting",
               "loop_items",
               "test_extension.card_hours",
               "journal_days"
             ]

      rows = SiteLimits.rows(ctx.site.id)

      assert {:ok, _} =
               SiteLimits.save(ctx.admin, ctx.site.id, rows, %{"test_extension.card_hours" => 3})

      assert MishkaCmsCore.Settings.get("automation.test_extension.card_hours", nil, ctx.site.id) ==
               10_800
    end
  end

  test "a published draft keeps only the limits a person typed, so the site's run limit holds",
       ctx do
    workflow = published!(ctx)
    refute Map.has_key?(workflow.draft["limits"] || %{}, "max_run_seconds")

    rows = SiteLimits.rows(ctx.site.id)
    {:ok, _} = SiteLimits.save(ctx.admin, ctx.site.id, rows, %{"longest_run" => 1})
    run = MishkaAutomation.start_run!(%{workflow_id: workflow.id}, opts(ctx))
    assert DateTime.diff(run.deadline_at, DateTime.utc_now(), :second) in 3590..3600
  end
end
