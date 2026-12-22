# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.RunMasterNameTest do
  @moduledoc """
  A run a master started, which waits on a card for that master: whoever reads the run but may not
  read masters sees "A master" on its page, in its journal, in the files of runs and of the log and
  in the notices, and a master holding the user area sees the name.
  """

  # serve_localhost!/1 caches the master site for the node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.{People, RunEvent}
  alias MishkaAutomation.Run.{Export, LogFile}
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Notify.Notification

  setup :serve_localhost!
  setup :automation_site

  setup %{site: site, admin: admin} = ctx do
    opts = [actor: admin, tenant: site.id]
    master = create_user_with_permissions!(["*"])

    ask = %{
      "id" => "ask",
      "group" => "ask",
      "type" => "approval",
      "name" => "Ask first",
      "settings" => %{"prompt" => "Go on?", "answered_by" => ["user:" <> master.id]}
    }

    draft = %{
      "meta" => %{"name" => "Asks the master"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "ask", "name" => "ask"}],
      "steps" => [ask],
      "pipes" => []
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts)
    acting = AdminSite.acting(master, site.id)
    run = start_run!(%{workflow_id: workflow.id, input: %{}}, actor: acting, tenant: site.id)
    drain()

    viewer = create_admin("viewer@site.test", site.id, ["admin:dashboard:automation:workflow"])

    MishkaAutomation.add_member!(
      %{project_id: ctx.project.id, user_id: viewer.id, role: :viewer},
      opts
    )

    # Reads masters, and answers no card.
    reader =
      create_user_with_permissions!([
        "admin:dashboard:automation:workflow",
        "admin:dashboard:user"
      ])

    :ok = AdminSite.keep(reader, site.id)
    {:ok, run: run, opts: opts, viewer: viewer, reader: reader, name: People.display(master)}
  end

  test "the page says who can answer and who started it, a master by name to who may read it",
       ctx do
    for {person, said} <- [{ctx.viewer, "A master"}, {ctx.reader, ctx.name}] do
      {:ok, view, _html} =
        build_conn_for_host()
        |> log_in(person)
        |> live("/admin/dashboard/automation/runs/#{ctx.run.id}")

      render_async(view)

      # A master may answer any card, so the line of who can is for the others.
      case person.site_id do
        nil -> refute has_element?(view, "[data-testid=run-card-who]")
        _site -> assert has_element?(view, "[data-testid=run-card-who]", words(said))
      end

      assert has_element?(
               view,
               "[data-testid=run-journal-line]",
               words("Run started by #{said}, by hand")
             )

      assert render(view) =~ ctx.name == (said == ctx.name)
    end
  end

  test "the files of the runs and of the log name them by the same rule", ctx do
    runs = %{range: :today, columns: ["started_by"], format: :csv, site_id: ctx.site.id}

    log = %{format: :csv, leave_out_text: false, event_site_id: ctx.site.id}

    for {person, said} <- [{ctx.admin, "A master"}, {ctx.reader, ctx.name}] do
      {body, 1} = Export.make(runs, person)
      assert unmarked(body) =~ "#{said}, by hand"

      {body, _count} = LogFile.make(log, LogFile.reader(person, ctx.site.id))
      assert unmarked(body) =~ "Run started by #{said}, by hand"
      assert body =~ ctx.name == (said == ctx.name)
    end
  end

  test "no line of the run and no notice keeps the name for everybody", ctx do
    lines =
      RunEvent |> Ash.Query.for_read(:journal, %{run_id: ctx.run.id}, ctx.opts) |> Ash.read!()

    assert "Run started by A master, by hand" in Enum.map(lines, & &1.message)

    notices =
      Notification |> Ash.Query.filter(site_id == ^ctx.site.id) |> Ash.read!(authorize?: false)

    refute inspect({lines, notices}) =~ ctx.name
  end
end
