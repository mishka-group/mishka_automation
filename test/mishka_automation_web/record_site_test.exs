# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.RecordSiteTest do
  @moduledoc """
  A master on the page of one record picks another site in the top bar: the page goes to that area's list with
  a line that says whose the record is. All sites and the record's own site keep the page. Opened with another
  site picked, the page tells a master where to look, and a site's admin nothing of other sites.
  """
  # serve_localhost!/1 marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.StandInRunner, only: [ready_machine!: 2]
  import MishkaCmsCore.Test.Admin
  import Phoenix.LiveViewTest, except: [open_browser: 1]

  require Ash.Query

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.{EvalSuite, HubServer, Provision, Wait}
  alias MishkaAutomation.Test.{Knowledge, OutsideServer}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite

  setup :serve_localhost!

  setup ctx do
    admin = create_user_with_permissions!(["*"], site_id: ctx.site.id)
    Provision.install(ctx.site.id, admin)
    %{admin: admin}
  end

  setup :automation_site

  setup ctx do
    master = create_admin("record-site-master@example.com")
    :ok = AdminSite.keep(master, ctx.site.id)

    %{
      master: master,
      other: create_site!(),
      conn: log_in(build_conn_for_host(), master),
      workflow: made(:workflow, ctx, name: "Nightly digest", project_id: ctx.project.id)
    }
  end

  defp made(what, ctx, input),
    do: Generator |> apply(what, [input ++ opts(ctx)]) |> Generator.generate()

  defp open(conn, path) do
    {:ok, view, _html} = live(conn, path)
    _first = render_async(view)
    _then = render_async(view)
    view
  end

  # As the top bar's switcher does it: the pick is kept, and the page is told.
  defp pick(view, ctx, site_id) do
    :ok = AdminSite.keep(ctx.master, site_id)
    send(view.pid, {:admin_site_chosen, site_id})
  end

  # `path` and the page it is on, the name of its record, and the list a switch goes to.
  defp left(ctx, path, name, list) do
    :ok = AdminSite.keep(ctx.master, ctx.site.id)
    view = open(ctx.conn, path)
    pick(view, ctx, ctx.other.id)
    {to, flash} = assert_redirect(view)

    assert {path, to} == {path, list}

    assert unmarked(flash["info"]) ==
             "\"#{name}\" belongs to #{ctx.site.name}. This is the list of #{ctx.other.name}."
  end

  defp asks!(ctx) do
    draft = %{
      "meta" => %{"name" => "Asks"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [
        %{
          "id" => "ask",
          "group" => "g",
          "type" => "approval",
          "name" => "Ask",
          "settings" => %{"prompt" => "Send it?", "answered_by" => ["role:publisher"]}
        }
      ]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(%{workflow_id: workflow.id, input: %{}}, opts(ctx))
    drain()

    card =
      Wait
      |> Ash.Query.filter(run_id == ^run.id and kind == :decision)
      |> Ash.read_one!(opts(ctx))

    {run, card}
  end

  defp server!(ctx) do
    outside = OutsideServer.start!(tools: [OutsideServer.tool("list_issues", read: true)])

    HubServer
    |> Ash.Changeset.for_create(
      :add,
      %{name: "Issues", url: outside.url, auth: "none", prefix: "issues"},
      opts(ctx)
    )
    |> Ash.create!()
  end

  test "a pick in the top bar goes to the list of the picked site and says whose the workflow is",
       ctx do
    view = open(ctx.conn, Routes.workflow_path(ctx.workflow.id))
    view |> element("[data-testid=site-switcher-site-#{ctx.other.id}]") |> render_click()

    assert {to, %{"info" => said}} = assert_redirect(view)
    assert to == Routes.workflows_path()
    assert unmarked(said) =~ "belongs to #{ctx.site.name}"

    list = open(ctx.conn, to)
    assert has_element?(list, "[data-testid=site-switcher-name]", ctx.other.name)
    refute render(list) =~ "Nightly digest"
  end

  test "every record page goes to its list", ctx do
    {run, card} = asks!(ctx)
    task = made(:coding_task, ctx, project_id: ctx.project.id, title: "Feed shows drafts")
    machine = ready_machine!(ctx, name: "Desk")
    bot = made(:bot, ctx, name: "Desk bot")
    client = made(:hub_key, ctx, name: "ci-read")
    mcp = made(:hub_mcp, ctx, key: "shop", name: "Shop helper", tools: ["workflows.list"])
    memory = Knowledge.memory!(ctx.site)
    note = made(:knowledge_note, ctx, memory_id: memory.id, title: "Refunds")
    connection = made(:connection, ctx, name: "Mail")
    provider = made(:model_provider, ctx, name: "Our Claude")

    skill =
      MishkaAutomation.create_skill!(
        %{
          title: "House style",
          files: [
            %{
              path: "SKILL.md",
              text: "---\nname: house-style\ndescription: How we write.\n---\n\nBe short."
            }
          ]
        },
        opts(ctx)
      )

    {:ok, %EvalSuite{} = suite} = MishkaAutomation.Evals.suite("automation.coding", ctx.site.id)

    left(ctx, Routes.workflow_path(ctx.workflow.id), "Nightly digest", Routes.workflows_path())
    left(ctx, Routes.run_path(run.id), "Run ##{run.number}", Routes.runs_path())
    left(ctx, Routes.decisions_path(card.id), "Ask", Routes.decisions_path())
    left(ctx, Routes.coding_job_path(task.id), "Feed shows drafts", Routes.agents_path())
    left(ctx, Routes.machine_path(machine.id), "Desk", Routes.agents_path())
    left(ctx, Routes.bot_path(bot.id), "Desk bot", Routes.bots_path())
    left(ctx, Routes.eval_suite_path(suite.id), "Coding agents", Routes.evals_path())
    left(ctx, Routes.hub_client_path(client.id), "ci-read", Routes.hub_clients_path())
    left(ctx, Routes.hub_server_path(server!(ctx).id), "Issues", Routes.hub_path())
    left(ctx, Routes.hub_mcp_path(mcp.key), "Shop helper", Routes.hub_path())
    left(ctx, Routes.knowledge_note_path(note.id), "Refunds", Routes.knowledge_path())
    left(ctx, Routes.skill_path(skill.slug), "House style", Routes.library_path())
    left(ctx, Routes.connection_path(connection), "Mail", Routes.settings_path("connections"))
    left(ctx, Routes.provider_path(provider.slug), "Our Claude", Routes.settings_path("models"))

    left(
      ctx,
      Routes.person_path(ctx.admin.id),
      MishkaAutomation.People.display(ctx.admin),
      Routes.people_path()
    )

    left(
      ctx,
      Routes.control_path(trace: run.id),
      "Run ##{run.number} · Asks",
      Routes.control_path()
    )
  end

  test "All sites, and the record's own site, keep the page", ctx do
    path = Routes.workflow_path(ctx.workflow.id)

    for {from, to} <- [{ctx.site.id, AdminSite.all()}, {AdminSite.all(), ctx.site.id}] do
      :ok = AdminSite.keep(ctx.master, from)
      view = open(ctx.conn, path)
      pick(view, ctx, to)
      assert {^path, flash} = assert_redirect(view)
      assert flash == %{}
    end
  end

  test "what every site has stays too: a suite addressed by its part", ctx do
    path = Routes.eval_suite_path("coding")
    view = open(ctx.conn, path)
    pick(view, ctx, ctx.other.id)
    assert {^path, _flash} = assert_redirect(view)
  end

  test "opened with another site picked, a master is told where to look and a site's admin is not",
       ctx do
    path = Routes.workflow_path(ctx.workflow.id)
    :ok = AdminSite.keep(ctx.master, ctx.other.id)
    html = ctx.conn |> open(path) |> render() |> unmarked()
    assert html =~ "You are looking at #{ctx.other.name} only."
    refute html =~ "It was deleted, or you may not see it."
    refute html =~ "Nightly digest"

    html =
      build_conn_for_host()
      |> log_in(ctx.admin)
      |> open(Routes.workflow_path(Ash.UUIDv7.generate()))
      |> render()

    assert html =~ "It was deleted, or you may not see it."
    refute html =~ "All sites"
  end
end
