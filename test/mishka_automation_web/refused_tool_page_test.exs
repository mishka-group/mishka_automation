# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.RefusedToolPageTest do
  @moduledoc """
  A step whose tool refuses its input (#269) says so in a sentence that names the field on every
  page that shows the run's reason, the run's own page and the workflow's, and the Runs list shows
  none of the error, for a site admin and a master. A reason stored as the error's own text before the engine said it in
  words is not shown there either.
  """
  # serve_localhost!/1 caches the master site for the node; the tools are a plugin on a global event.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Test.Installer

  @moduletag :capture_log
  @internals ~r/Bread Crumbs|\*\* \(|Ash\.|Invalid Error|\.ex:\d+|Value:/
  @raw """
  Bread Crumbs:
    > Error returned from: MishkaAutomation.Project.create

  Invalid Error

  * attribute name is required
    (ash 3.42.1) lib/ash/changeset/changeset.ex:3136: Ash.Changeset.do_for_action/4
  """

  setup :serve_localhost!
  setup :automation_site

  setup %{site: site, admin: admin} do
    Installer.register!(MishkaAutomation.Test.Hooks.Tools, Operation.event())
    master = create_user_with_permissions!(["*"])
    :ok = AdminSite.keep(master, site.id)
    opts = [actor: admin, tenant: site.id]

    draft = %{
      "meta" => %{"name" => "Use a tool"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [
        %{
          "id" => "use",
          "group" => "g",
          "type" => "cms.tool_call",
          "name" => "Make it",
          "retry" => %{"max_attempts" => 1},
          "settings" => %{
            "tool" => "automation_test:project:create",
            "args" => %{"name" => "{{input.gone}}"}
          }
        }
      ]
    }

    project = create_project!(%{name: "Desk"}, opts)
    workflow = published_workflow!(%{project_id: project.id, draft: draft}, opts)
    workflow = at_level!(workflow, 4)
    run = start_run!(%{workflow_id: workflow.id}, opts)
    drain()

    %{
      run: run,
      pages: [Routes.run_path(run.id), Routes.runs_path(), Routes.workflow_path(workflow.id)],
      people: [admin, master]
    }
  end

  defp seen(ctx) do
    for person <- ctx.people, page <- ctx.pages do
      {:ok, view, _html} = build_conn_for_host() |> log_in(person) |> live(page)
      html = view |> settled() |> render()
      {page, html |> LazyHTML.from_document() |> LazyHTML.text() |> unmarked()}
    end
  end

  test "the reason names the field where it is shown", ctx do
    for {page, text} <- seen(ctx) do
      if page != Routes.runs_path(), do: assert(text =~ "Name is required", page)
      refute text =~ @internals, page
    end
  end

  test "a reason kept as the error's own text is not shown", ctx do
    for table <- ["mishka_automation_step_runs", "mishka_automation_runs"] do
      key = if table == "mishka_automation_runs", do: "id", else: "run_id"

      MishkaAutomation.Repo.query!("UPDATE #{table} SET error = $2 WHERE #{key} = $1", [
        Ecto.UUID.dump!(ctx.run.id),
        "Make it failed: " <> @raw
      ])
    end

    for {page, text} <- seen(ctx), do: refute(text =~ @internals, page)
  end
end
