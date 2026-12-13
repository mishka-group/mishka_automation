# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.TopbarSearchTest do
  @moduledoc """
  The top bar's search in Automation (#75), through the core's `"topbar:search"` event: pages,
  workflows, the cards a person may answer, a run by its number and people, each only for a
  person who may open its page and only of the sites they read; the box's words on an Automation
  page.
  """
  # The hook is registered on a global event.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Hooks.TopbarSearch
  alias MishkaCmsCore.Layouts.TopbarSearch, as: Box
  alias MishkaCmsCore.Test.Installer

  @draft %{
    "meta" => %{"name" => "Weekly digest"},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [
      %{
        "id" => "ask",
        "group" => "main",
        "type" => "approval",
        "name" => "Ask",
        "settings" => %{"prompt" => "Publish the digest?", "answered_by" => ["role:publisher"]}
      }
    ]
  }

  setup :automation_site

  setup %{site: site, admin: admin, project: project} do
    Installer.register!(TopbarSearch, Box.event())
    opts = [actor: admin, tenant: site.id]
    workflow = published_workflow!(%{project_id: project.id, draft: @draft}, opts)
    run = start_run!(%{workflow_id: workflow.id}, opts)

    card =
      MishkaAutomation.Wait
      |> Ash.Changeset.for_create(
        :open,
        %{
          run_id: run.id,
          step_id: "ask",
          kind: :decision,
          decision: %{
            "kind" => "approval",
            "prompt" => "Publish the digest?",
            "answered_by" => ["user:" <> admin.id]
          }
        },
        tenant: site.id,
        authorize?: false
      )
      |> Ash.create!()

    %{workflow: workflow, run: run, card: card}
  end

  defp found(query, user) do
    query
    |> Box.collect(%{current_user: load(user), current_site: nil, current_path: nil, view: nil})
    |> Map.new(&{&1.id, Enum.map(&1.rows, fn row -> {row.title, row.link} end)})
  end

  defp load(user), do: Ash.load!(user, :permissions, authorize?: false)

  test "a site's admin finds the workflow, its card, its run by number and the Automation page",
       ctx do
    found = found("digest", ctx.admin)

    assert {"Weekly digest", "/admin/dashboard/automation/workflows/#{ctx.workflow.id}"} in found[
             "automation-workflows"
           ]

    assert {"Publish the digest?", "/admin/dashboard/automation/decisions?card=#{ctx.card.id}"} in found[
             "automation-cards"
           ]

    runs = found("##{ctx.run.number}", ctx.admin)["automation-runs"]

    assert {"Run ##{ctx.run.number}", "/admin/dashboard/automation/runs/#{ctx.run.id}"} in Enum.map(
             runs,
             fn {label, path} -> {unmarked(label), path} end
           )

    assert {"Decisions", "/admin/dashboard/automation/decisions"} in found("decis", ctx.admin)[
             "automation-pages"
           ]

    person = "/admin/dashboard/automation/people/#{ctx.admin.id}"
    assert [{_name, ^person}] = found("#{ctx.admin.email}", ctx.admin)["automation-people"]
  end

  test "another site's person finds none of it, and someone without Automation finds nothing",
       ctx do
    other = create_site!()

    stranger =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    assert found("digest", stranger) |> Map.drop(["automation-pages"]) == %{}

    blogger = create_user_with_permissions!(["admin:dashboard:blog:*"], site_id: ctx.site.id)
    assert found("digest", blogger) == %{}
    assert found("decis", blogger) == %{}
  end

  test "a master finds every site's workflow", ctx do
    master = create_user_with_permissions!(["*"])
    assert {"Weekly digest", _link} = hd(found("weekly", master)["automation-workflows"])
    assert ctx.workflow.site_id == ctx.site.id
  end

  test "the box says what it searches on an Automation page, and nothing elsewhere", ctx do
    context = %{current_user: load(ctx.admin), current_site: nil, view: nil}

    assert Box.placeholder(Map.put(context, :current_path, "/admin/dashboard/automation/runs")) ==
             "Search workflows, people, cards and runs…"

    assert Box.placeholder(Map.put(context, :current_path, "/admin/dashboard/blog")) == nil
  end
end
