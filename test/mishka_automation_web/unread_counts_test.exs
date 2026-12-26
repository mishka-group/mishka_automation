# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.UnreadCountsTest do
  @moduledoc """
  No admin page says a number before it read it: every live route of
  `MishkaAutomationWeb.Routes.routes/1`, and each tab its page links to, is drawn before its reads
  arrive (the first answer of the server, and the page as it connects) and shows no 0 there, as a
  site admin, a master with a site picked and a master on All sites. A count that is not read yet
  is `MishkaAutomationWeb.Components.count_loading/1`.

  A new page is in the test by its route; one with a `:param` in its address adds its record to
  `address/2`, and a number it reads before it is drawn goes to `@known`.
  """
  use MishkaAutomation.Test.HubPageCase

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Test.{AI, Knowledge}
  alias MishkaAutomationWeb.Routes

  # A number 0 of its own: not the end of 10, of 10:00 or of 2.0, nor the start of 0.5.
  @zero ~r/(?<![\d.,:#–-])0(?![\d.,:–-]|\s*[–-]\s*\d)/u

  # The numbers a page reads before it is drawn at all, and the words of its rules and forms.
  @known %{
    "/automation/knowledge/notes/:id" => ["Read in 0 runs", "Found 0 times"],
    "/automation/evals/:id" => ["0 cases"],
    "/automation/hub/clients/:id" => ["0 of its tools ask", "0 tools of its group"],
    "/automation/hub/mcps/:key" => ["read, 0 change", "0 across its keys", "Showing 0 Tool"],
    "/automation/hub/servers/:id" => [
      "0 read, 1 act, 0 never",
      "Signed in 0 people",
      "People signed in 0"
    ],
    "/automation/people" => ["0 means they cannot start a run that costs"],
    "/automation/runs/:id" => ["Tokens so far 0"],
    "/automation/settings" => ["Calls today 0"],
    "/automation/settings/connections" => ["Calls today 0"],
    "/automation/settings/connections/:slug" => ["0 workflows", "Calls today 0"],
    "/automation/settings/providers/:id" => ["0 to 1,000", "0 to 5", "0 means no cap"],
    "/automation/trust" => ["0 failed in 7 days"],
    "/automation/workflows/:id" => [
      "0 runs at this level",
      "0 runs in a row"
    ]
  }

  setup %{site: site} do
    AI.plug_stand_in()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    opts = [actor: admin, tenant: site.id]
    %{workflow: workflow} = live_workflow(%{"type" => "manual"}, site: site, admin: admin)
    run = start_run!(%{workflow_id: workflow.id}, opts)
    %{provider: provider} = model_provider!("anthropic", ["claude-opus-5-5"], opts)

    connection =
      [name: "Warehouse", kind: "api_key", base_url: "https://warehouse.example.com"]
      |> Kernel.++(opts)
      |> Generator.connection()
      |> Generator.generate()

    server =
      Ash.Seed.seed!(MishkaAutomation.HubServer, %{
        site_id: site.id,
        name: "Tracker",
        url: "https://tracker.example.com/mcp",
        auth: "oauth",
        prefix: "tracker",
        health: :healthy,
        tools: [%{"name" => "list"}]
      })

    everywhere = create_user_with_permissions!(["*"])

    %{
      admin: admin,
      conns: [
        log_in(build_conn_for_host(), admin),
        log_in(build_conn_for_host(), everywhere)
      ],
      workflow: workflow,
      run: run,
      provider: provider,
      connection: connection,
      server: server,
      note: site |> Knowledge.memory!(name: "Shop") |> Knowledge.note!(title: "Refunds")
    }
  end

  defp address("/automation/workflows/:id", ctx), do: Routes.workflow_path(ctx.workflow.id)
  defp address("/automation/runs/:id", ctx), do: "#{Routes.runs_path()}/#{ctx.run.id}"
  defp address("/automation/library/steps/:key", _ctx), do: Routes.step_type_path("http")
  defp address("/automation/library/tools/:name", _ctx), do: Routes.tool_path("workflows.read")
  defp address("/automation/people/:id", ctx), do: Routes.person_path(ctx.admin.id)

  defp address("/automation/knowledge/notes/:id", ctx),
    do: Routes.knowledge_note_path(ctx.note.id)

  # The teams stand on the Bots page.
  defp address("/automation/bots/teams", _ctx), do: Routes.bots_path()
  defp address("/automation/evals/:id", _ctx), do: Routes.eval_suite_path("knowledge")
  defp address("/automation/hub/clients/:id", ctx), do: Routes.hub_client_path(ctx.key.id)
  defp address("/automation/hub/servers/:id", ctx), do: Routes.hub_server_path(ctx.server.id)

  defp address("/automation/hub/site-servers/:key", _ctx),
    do: Routes.hub_site_server_path("Mishka Automation")

  defp address("/automation/hub/mcps/:key", _ctx), do: Routes.hub_mcp_path("read")

  defp address("/automation/settings/connections/:slug", ctx),
    do: Routes.connection_path(ctx.connection)

  defp address("/automation/settings/providers/:id", ctx),
    do: Routes.provider_path(ctx.provider.slug)

  defp address("/automation/settings/plugins/:id", _ctx), do: Routes.plugin_path("anthropic")

  defp address("/automation/settings/connections", _ctx),
    do: Routes.settings_path("connections")

  defp address(path, _ctx), do: "/admin/dashboard" <> path

  defp page(html), do: LazyHTML.from_document(html)

  defp zeros(page, known) do
    text = page |> LazyHTML.to_tree() |> said() |> unmarked() |> String.split() |> Enum.join(" ")
    # A made key's own characters are not a count.
    text = text |> String.replace(known, "") |> String.replace(~r/mhub_\S+/, "")

    @zero
    |> Regex.scan(text, return: :index)
    |> Enum.map(fn [{at, 1}] -> binary_slice(text, max(at - 40, 0), 90) end)
  end

  # What a person reads, every piece of text apart from the next.
  defp said(nodes) when is_list(nodes), do: Enum.map_join(nodes, " ", &said/1)
  defp said({tag, _attributes, _children}) when tag in ~w(head style script), do: ""
  defp said({:comment, _text}), do: ""
  defp said({_tag, _attributes, children}), do: said(children)
  defp said(text) when is_binary(text), do: text

  # The page's own tabs: links to its address with another `tab` or `section`.
  defp tabs(page, address) do
    %{path: own} = URI.parse(address)

    page
    |> LazyHTML.query("a[href]")
    |> LazyHTML.attribute("href")
    |> Enum.filter(&(&1 =~ ~r/^#{Regex.escape(own)}\?(tab|section)=[^&#]+$/))
    |> Enum.uniq()
  end

  defp drawn(conn, address) do
    conn = get(conn, address)
    first = conn |> html_response(200) |> page()
    {:ok, view, html} = live(conn)
    render_async(view)
    {[first, page(html)], view |> render() |> page()}
  end

  defp unread(conn, address, known) do
    {early, settled} = drawn(conn, address)

    others =
      for tab <- tabs(settled, address), {pages, _settled} = drawn(conn, tab), do: {tab, pages}

    for {tab, pages} <- [{address, early} | others], page <- pages, said <- zeros(page, known) do
      {tab, said}
    end
  end

  for {:live, path, module, action} <- Routes.routes(:admin) do
    test "#{path} (#{inspect(module)} #{action}) says no 0 before its reads arrive", ctx do
      address = address(unquote(path), ctx)
      known = Map.get(@known, unquote(path), [])

      for conn <- [ctx.master_conn | ctx.conns] do
        assert conn |> unread(address, known) |> Enum.uniq() == []
      end
    end
  end
end
