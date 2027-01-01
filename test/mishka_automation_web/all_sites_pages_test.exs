# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AllSitesPagesTest do
  @moduledoc """
  Every admin page of Automation (`MishkaAutomationWeb.Routes.routes/1`), opened by a master on All sites with
  data in two sites, shows what it shows of every site and never asks to pick a site first.

  A page that still asks stands in `@asks_still` with its route; a page that no longer does must leave the list,
  and a new route must say which address it is tried at (`address/2`).
  """
  # serve_localhost!/1 marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.StandInRunner, only: [ready_machine!: 2]
  import MishkaCmsCore.Test.Admin
  import Phoenix.LiveViewTest, except: [open_browser: 1]

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.{EvalSuite, HubServer, Provision}
  alias MishkaAutomation.Test.{Knowledge, OutsideServer, Titles}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite

  @asks ~r/\bpick (a|one|its|the) site\b|\bsite first\b|\bopen its site\b/i

  @asks_still [
    "/automation/library/steps/:key",
    "/automation/settings",
    "/automation/settings/connections",
    "/automation/trust",
    "/automation/settings/providers/:id",
    "/automation/knowledge",
    "/automation/bots/channels/:platform",
    "/automation/bots/channels/:platform/connect",
    "/automation/bots/channels/practice/chat",
    "/automation/agents",
    "/automation/checks",
    "/automation/evals",
    "/automation/hub"
  ]

  setup :serve_localhost!

  setup ctx do
    admin = create_user_with_permissions!(["*"], site_id: ctx.site.id)
    Provision.install(ctx.site.id, admin)
    %{admin: admin}
  end

  setup :automation_site

  setup ctx do
    master = create_admin("all-sites-pages@example.com")
    :ok = AdminSite.keep(master, AdminSite.all())
    other = create_site!()
    other_admin = create_user_with_permissions!(["*"], site_id: other.id)
    Provision.install(other.id, other_admin)

    data!(%{ctx | site: other, admin: other_admin})
    Map.merge(data!(ctx), %{conn: log_in(build_conn_for_host(), master), other: other})
  end

  defp data!(%{admin: admin, site: site} = ctx) do
    by = [actor: admin, tenant: site.id]
    made = fn what, input -> Generator |> apply(what, [input ++ by]) |> Generator.generate() end
    project = made.(:project, name: "Desk")
    workflow = published_workflow!(%{project_id: project.id, draft: Titles.draft("Digest")}, by)
    memory = Knowledge.memory!(site)
    {:ok, %EvalSuite{} = suite} = MishkaAutomation.Evals.suite("automation.coding", site.id)

    records = %{
      workflow: workflow,
      run: made.(:run, workflow_id: workflow.id),
      task: made.(:coding_task, project_id: project.id),
      machine: ready_machine!(Map.put(ctx, :project, project), name: "Desk"),
      bot: made.(:bot, name: "Desk bot"),
      client: made.(:hub_key, name: "ci-read"),
      mcp: made.(:hub_mcp, key: "shop", name: "Shop", tools: ["workflows.list"]),
      note: made.(:knowledge_note, memory_id: memory.id, title: "Refunds"),
      connection: made.(:connection, name: "Mail"),
      provider: made.(:model_provider, kind: "anthropic", name: "Anthropic"),
      suite: suite,
      server: server!(by)
    }

    drain()
    records
  end

  defp server!(by) do
    outside = OutsideServer.start!(tools: [OutsideServer.tool("list_issues", read: true)])

    HubServer
    |> Ash.Changeset.for_create(
      :add,
      %{name: "Issues", url: outside.url, auth: "none", prefix: "issues"},
      by
    )
    |> Ash.create!()
  end

  # The addresses a route is tried at.
  defp address("/automation/workflows/:id", ctx), do: [Routes.workflow_path(ctx.workflow.id)]
  defp address("/automation/runs/:id", ctx), do: [Routes.run_path(ctx.run.id)]
  defp address("/automation/library/steps/:key", _ctx), do: [Routes.step_type_path("approval")]

  defp address("/automation/library/tools/:name", _ctx),
    do: [
      Routes.tool_path("workflows.list"),
      Routes.tool_path("workflows.list", "used"),
      Routes.tool_path("workflows.list", "calls")
    ]

  defp address("/automation/library/skills/:slug", _ctx),
    do: [Routes.skill_path("writing-a-blog-post")]

  defp address("/automation/settings", _ctx),
    do: Enum.map([nil, "models", "knowledge", "channels", "people"], &Routes.settings_path/1)

  defp address("/automation/settings/connections/:slug", ctx),
    do: [Routes.connection_path(ctx.connection)]

  defp address("/automation/settings/providers/:id", _ctx),
    do: [Routes.provider_path("anthropic")]

  defp address("/automation/settings/plugins/:id", _ctx),
    do: [Routes.plugin_path("mishka_automation")]

  defp address("/automation/people/:id", ctx), do: [Routes.person_path(ctx.workflow.owner_id)]

  defp address("/automation/knowledge/notes/:id", ctx),
    do: [Routes.knowledge_note_path(ctx.note.id)]

  defp address("/automation/bots/teams/:id", _ctx), do: [Routes.team_path(Ash.UUIDv7.generate())]

  defp address("/automation/bots/channels/practice/chat", _ctx), do: [Routes.practice_path()]

  defp address("/automation/bots/channels/:platform", _ctx), do: [Routes.channel_path("practice")]

  defp address("/automation/bots/channels/:platform/connect", _ctx),
    do: [Routes.channel_connect_path("practice")]

  defp address("/automation/bots/:id", ctx), do: [Routes.bot_path(ctx.bot.id)]
  defp address("/automation/agents/jobs/:id", ctx), do: [Routes.coding_job_path(ctx.task.id)]
  defp address("/automation/agents/machines/:id", ctx), do: [Routes.machine_path(ctx.machine.id)]
  defp address("/automation/evals/:id", ctx), do: [Routes.eval_suite_path(ctx.suite.id)]
  defp address("/automation/hub/clients/:id", ctx), do: [Routes.hub_client_path(ctx.client.id)]
  defp address("/automation/hub/servers/:id", ctx), do: [Routes.hub_server_path(ctx.server.id)]

  defp address("/automation/hub/site-servers/:key", _ctx),
    do: [Routes.hub_site_server_path("Mishka CMS")]

  defp address("/automation/hub/mcps/:key", _ctx), do: [Routes.hub_mcp_path("automation")]

  defp address("/automation/trust", _ctx),
    do: [Routes.trust_path(), Routes.trust_path(view: "year")]

  defp address(route, _ctx) do
    refute route =~ ":", "say in address/2 where #{route} is tried"
    ["/admin/dashboard" <> route]
  end

  defp asks(conn, path) do
    case live(conn, path) do
      {:ok, view, _html} -> view |> settled() |> render() |> LazyHTML.from_fragment() |> asked()
      {:error, {kind, %{to: to}}} when kind in [:live_redirect, :redirect] -> asks(conn, to)
    end
  end

  # A form with a Site field says at its other fields that the site comes first: it asks for nothing outside it.
  defp asked(html) do
    of_forms =
      for form <- LazyHTML.query(html, "form"),
          Enum.any?(LazyHTML.query(form, "[name*='site_id']")),
          said <- said(form),
          do: said

    Enum.uniq(said(html) -- of_forms)
  end

  defp said(html), do: @asks |> Regex.scan(LazyHTML.text(html)) |> Enum.map(&hd/1)

  test "no page asks a master on All sites to pick a site", ctx do
    asking =
      for {:live, route, _view, _action} <- Routes.routes(:admin),
          path <- address(route, ctx),
          [_ | _] = said <- [asks(ctx.conn, path)],
          do: {route, path, said}

    new = Enum.reject(asking, &(elem(&1, 0) in @asks_still))
    done = @asks_still -- Enum.map(asking, &elem(&1, 0))

    assert {new, done} == {[], []},
           "asks anew: #{inspect(new)}; asks no longer, so take it off @asks_still: #{inspect(done)}"
  end
end
