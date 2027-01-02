# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.RecordSiteTest do
  @moduledoc """
  The page of one record opens for a master with its own site, another site or All sites picked, says whose it is
  and works in the record's own site; another pick leaves it as it is. Another site's admin finds nothing at the
  same address, also when it names the site.
  """
  # serve_localhost!/1 marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.StandInRunner, only: [ready_machine!: 2]
  import MishkaAutomationWeb.Overview.Parts, only: [number: 1]
  import MishkaCmsCore.Test.Admin
  import MishkaCmsCore.Test.Text, only: [unmarked: 1]
  import Phoenix.LiveViewTest, except: [open_browser: 1]

  require Ash.Query

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.{EvalSuite, HubServer, People, Provision, Wait}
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
    other = create_site!()
    other_admin = create_user_with_permissions!(["*"], site_id: other.id)
    Provision.install(other.id, other_admin)

    %{
      master: master,
      other: other,
      other_admin: other_admin,
      other_conn: log_in(build_conn_for_host(other.host), other_admin),
      conn: log_in(build_conn_for_host(), master),
      workflow: made(:workflow, ctx, name: "Nightly digest", project_id: ctx.project.id)
    }
  end

  defp made(what, ctx, input),
    do: Generator |> apply(what, [input ++ opts(ctx)]) |> Generator.generate()

  defp open(conn, path) do
    case live(conn, path) do
      {:ok, view, _html} -> settled(view)
      {:error, {:live_redirect, %{to: to}}} -> open(conn, to)
    end
  end

  # As the top bar's switcher does it: the pick is kept, and the page is told.
  defp pick(view, ctx, site_id) do
    :ok = AdminSite.keep(ctx.master, site_id)
    send(view.pid, {:admin_site_chosen, site_id})
  end

  # The page at `path` shows `name` and says whose it is, with another site and with All sites picked; with its
  # own site picked it says nothing of it. Another site's admin finds nothing there.
  defp opens(ctx, path, name) do
    for picked <- [ctx.other.id, AdminSite.all()] do
      :ok = AdminSite.keep(ctx.master, picked)
      view = open(ctx.conn, path)
      assert {path, unmarked(render(view)) =~ name} == {path, true}
      assert has_element?(view, "[data-role=site-label]", ctx.site.name), path
    end

    :ok = AdminSite.keep(ctx.master, ctx.site.id)
    view = open(ctx.conn, path)
    assert {path, unmarked(render(view)) =~ name} == {path, true}
    refute has_element?(view, "[data-role=site-label]", ctx.site.name), path

    refused = open(ctx.other_conn, path <> site_of(path, ctx))
    assert {path, unmarked(render(refused)) =~ name} == {path, false}
    refute render(refused) =~ ctx.site.name, path
  end

  # The address may name the site, which says nothing to another site's people.
  defp site_of(path, ctx),
    do: if(String.contains?(path, "?"), do: "&", else: "?") <> "site=" <> ctx.site.id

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

  defp skill!(ctx) do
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
  end

  defp server!(ctx) do
    tool = OutsideServer.tool("list_issues", read: true, description: "Lists open issues.")
    outside = OutsideServer.start!(tools: [tool])

    HubServer
    |> Ash.Changeset.for_create(
      :add,
      %{name: "Issues of the shop", url: outside.url, auth: "none", prefix: "issues"},
      opts(ctx)
    )
    |> Ash.create!()
    |> tap(fn _server -> drain() end)
  end

  test "every record page opens from any pick for a master, and never for another site's admin",
       ctx do
    {run, card} = asks!(ctx)
    task = made(:coding_task, ctx, project_id: ctx.project.id, title: "Feed shows drafts")
    machine = ready_machine!(ctx, name: "Desk seven")
    bot = made(:bot, ctx, name: "Desk bot")
    client = made(:hub_key, ctx, name: "ci-read")
    mcp = made(:hub_mcp, ctx, key: "shop", name: "Shop helper", tools: ["workflows.list"])
    memory = Knowledge.memory!(ctx.site)
    note = made(:knowledge_note, ctx, memory_id: memory.id, title: "Refunds in June")
    connection = made(:connection, ctx, name: "Mail of the shop")
    provider = made(:model_provider, ctx, name: "Our Claude")
    skill = skill!(ctx)
    {:ok, %EvalSuite{} = suite} = MishkaAutomation.Evals.suite("automation.coding", ctx.site.id)

    opens(ctx, Routes.workflow_path(ctx.workflow.id), "Nightly digest")
    opens(ctx, Routes.run_path(run.id), "Send it?")
    opens(ctx, Routes.coding_job_path(task.id), "Feed shows drafts")
    opens(ctx, Routes.machine_path(machine.id), "Desk seven")
    opens(ctx, Routes.bot_path(bot.id), "Desk bot")
    opens(ctx, Routes.eval_suite_path(suite.id), "A failure stops")
    opens(ctx, Routes.hub_client_path(client.id), "ci-read")
    opens(ctx, Routes.hub_server_path(server!(ctx).id), "Issues of the shop")
    opens(ctx, Routes.hub_mcp_path(mcp.key), "Shop helper")
    opens(ctx, Routes.knowledge_note_path(note.id), "Refunds in June")
    opens(ctx, Routes.skill_path(skill.slug), "House style")
    opens(ctx, Routes.connection_path(connection), "Mail of the shop")
    opens(ctx, Routes.connection_path(%{connection | slug: connection.id}), "Mail of the shop")
    opens(ctx, Routes.provider_path(provider.slug), "Our Claude")
    opens(ctx, Routes.person_path(ctx.admin.id), People.display(ctx.admin))
    opens(ctx, Routes.tool_path("outside:issues:list_issues"), "Lists open issues.")
    opens(ctx, Routes.control_path(trace: run.id), "Run ##{number(run.number)} · Asks")

    :ok = AdminSite.keep(ctx.master, ctx.other.id)
    view = open(ctx.conn, Routes.decisions_path(card.id))
    assert has_element?(view, "[data-testid=card-of-another-site]", ctx.site.name)
    refute render(open(ctx.other_conn, Routes.decisions_path(card.id))) =~ "Send it?"
  end

  test "another pick leaves the page, and what was typed in it, and the page then says whose it is",
       ctx do
    view = open(ctx.conn, Routes.workflow_path(ctx.workflow.id))
    refute has_element?(view, "[data-testid=workflow-site]")

    view |> element("[data-testid=site-switcher-site-#{ctx.other.id}]") |> render_click()
    assert AdminSite.chosen(ctx.master) == ctx.other.id
    assert has_element?(view, "[data-testid=workflow-site]", ctx.site.name)
    assert has_element?(view, "[data-testid=site-switcher-name]", ctx.other.name)
    assert render(view) =~ "Nightly digest"

    pick(view, ctx, AdminSite.all())
    assert has_element?(view, "[data-testid=workflow-site]", ctx.site.name)

    pick(view, ctx, ctx.site.id)
    refute has_element?(view, "[data-testid=workflow-site]")
  end

  test "what a master changes on the page is the record's own site's", ctx do
    connection = made(:connection, ctx, name: "Mail")
    :ok = AdminSite.keep(ctx.master, ctx.other.id)

    view = open(ctx.conn, Routes.connection_path(connection))
    view |> element("[data-testid=connection-pause]") |> render_click()
    render_submit(view, "question_confirm", %{"reason" => "The key may have leaked"})

    assert %{paused_at: %DateTime{}, site_id: site_id} =
             Ash.get!(MishkaAutomation.Connection, connection.id, opts(ctx))

    assert site_id == ctx.site.id
  end

  test "a name two sites have is the one the address names, then the picked site's", ctx do
    there = %{ctx | site: ctx.other, admin: ctx.other_admin}
    made(:connection, ctx, name: "Mail")
    made(:connection, there, name: "Mail")
    path = Routes.connection_path(%{slug: "mail", site_id: nil})

    for {picked, asked, own} <- [
          {ctx.site, nil, ctx.site},
          {ctx.other, nil, ctx.other},
          {ctx.other, ctx.site, ctx.site},
          {ctx.site, ctx.other, ctx.other}
        ] do
      :ok = AdminSite.keep(ctx.master, picked.id)
      view = open(ctx.conn, path <> if(asked, do: "?site=" <> asked.id, else: ""))

      case own.id == picked.id do
        true -> refute has_element?(view, "[data-testid=connection-site]")
        false -> assert has_element?(view, "[data-testid=connection-site]", own.name)
      end

      refute has_element?(view, "[data-testid=record-not-here]")
    end
  end

  test "what every site has is the picked site's, also when another site has a row of the name",
       ctx do
    made(:model_provider, ctx, kind: "anthropic", name: "Anthropic")
    :ok = AdminSite.keep(ctx.master, ctx.other.id)

    view = open(ctx.conn, Routes.provider_path("anthropic"))
    refute has_element?(view, "[data-testid=provider-site]")

    view = open(ctx.conn, Routes.provider_path("anthropic", nil, ctx.site.id))
    assert has_element?(view, "[data-testid=provider-site]", ctx.site.name)
  end

  test "nobody's record is not here, and the sentence names no other site", ctx do
    :ok = AdminSite.keep(ctx.master, ctx.other.id)

    for conn <- [ctx.conn, ctx.other_conn] do
      html = conn |> open(Routes.workflow_path(Ash.UUIDv7.generate())) |> render()
      assert html =~ "It was deleted, or you may not see it."
    end
  end
end
