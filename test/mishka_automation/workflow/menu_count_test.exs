# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.MenuCountTest do
  @moduledoc """
  The number beside "Workflows" in the admin menu (#75) is the site's workflows that are not
  archived: it follows a workflow made, archived, brought back and deleted, never another site's,
  and a node that starts counts every site's once Oban runs.
  """
  # The menu's numbers are the node's (`MishkaCmsCore.Sidebar.Counts`), kept apart by site, and a
  # template of the tests is plugged into the node's event.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Resources.Notifiers.CountWorkflows
  alias MishkaCmsCore.Sidebar.Counts

  @counted [:mishka_cms, :automation_workflow, :counted]

  setup :automation_site

  defp shown(site_id), do: Counts.for_viewer(site_id)[CountWorkflows.key()]

  defp workflow!(ctx, name),
    do: create_workflow!(%{project_id: ctx.project.id, name: name}, opts(ctx))

  test "it follows the workflows made, archived, brought back and deleted", ctx do
    site_id = ctx.site.id
    ref = watch_telemetry([@counted])

    first = workflow!(ctx, "Weekly digest")
    assert_received {@counted, ^ref, %{workflows: 1}, %{site_id: ^site_id}}
    workflow!(ctx, "Restock shelves")
    assert shown(site_id) == {2, :plain}

    archived = MishkaAutomation.archive_workflow!(first, %{}, opts(ctx))
    assert shown(site_id) == {1, :plain}

    back = MishkaAutomation.unarchive_workflow!(archived, opts(ctx))
    assert shown(site_id) == {2, :plain}

    back
    |> MishkaAutomation.archive_workflow!(%{}, opts(ctx))
    |> MishkaAutomation.destroy_workflow!(opts(ctx))

    assert shown(site_id) == {1, :plain}
  end

  test "a template's workflow counts, its try counts only once it is kept", ctx do
    :ok = plug_in(:templates, MishkaAutomation.Test.Hooks.Templates)
    site_id = ctx.site.id

    {:ok, _made} = MishkaAutomation.create_from_template("test_ext.ping", %{}, opts(ctx))
    assert shown(site_id) == {1, :plain}

    {:ok, try} = MishkaAutomation.create_from_template("test_ext.ping", %{try: true}, opts(ctx))
    assert shown(site_id) == {1, :plain}
    assert CountWorkflows.count_all()[site_id] == 1

    {:ok, _kept} = MishkaAutomation.keep_template(try, opts(ctx))
    assert shown(site_id) == {2, :plain}
  end

  test "saving a draft counts nothing, and another site keeps its own number", ctx do
    workflow = workflow!(ctx, "Weekly digest")
    other = create_site!()
    Counts.put(CountWorkflows.key(), 7, :plain, other.id)
    ref = watch_telemetry([@counted])

    MishkaAutomation.save_draft!(workflow, %{"meta" => %{"name" => "Weekly"}}, opts(ctx))

    refute_received {@counted, ^ref, _measurements, _metadata}
    assert shown(ctx.site.id) == {1, :plain}
    assert shown(other.id) == {7, :plain}
  end

  test "a node that starts counts every site's workflows once Oban runs", ctx do
    site_id = ctx.site.id
    workflow!(ctx, "Weekly digest")

    assert [%{name: :count_workflows, cron: "@reboot"}] =
             AshOban.Info.oban_scheduled_actions(MishkaAutomation.Workflow)

    Counts.put(CountWorkflows.key(), 0, :plain, site_id)
    ref = watch_telemetry([@counted])

    assert :ok =
             Oban.Testing.perform_job(MishkaAutomation.Engine.Workers.CountWorkflows, %{},
               repo: Application.fetch_env!(:mishka_cms_core, :repo)
             )

    assert_receive {@counted, ^ref, %{workflows: 1}, %{site_id: ^site_id}}
    assert shown(site_id) == {1, :plain}
  end
end
