# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubMasterToolsTest do
  @moduledoc """
  A master's tools (`open_to: :master`, a resource with no tenant) are never offered to a site
  admin: not in the New MCP picker, not in the hub page's counts, not on a built-in MCP's page, and
  a forged save that names one is refused (`MishkaAutomation.Resources.Validations.HubMcpTools`).
  A master still gets every one.
  """
  use MishkaAutomation.Test.HubPageCase

  alias MishkaAutomation.Hub.Catalog
  alias MishkaAutomation.Hub.Page.{Facts, McpPage}
  alias MishkaAutomation.HubMcp

  @tool "workflows.read"

  # A master's tool the site offers, so only who reads decides whether it is shown.
  defp master_tool(site_id) do
    master = Catalog.master_only()
    %{name: name} = Enum.find(Catalog.site_library(site_id), &MapSet.member?(master, &1.name))
    name
  end

  defp open_new(view) do
    view |> element("[data-testid=hub-mcp-new]") |> render_click()
    render_async(view)
    view
  end

  defp search(view, text),
    do: view |> element("[data-testid=tools-pick-search]") |> render_change(%{"tools_q" => text})

  defp row(tool), do: "[data-testid=tools-pick-row][data-tool='#{tool}']"

  defp add(actor, tools, site_id) do
    HubMcp
    |> Ash.Changeset.for_create(:add, %{key: "forged", name: "Forged", tools: tools},
      actor: actor,
      tenant: site_id
    )
    |> Ash.create()
  end

  test "the New MCP picker offers a master's tool to a master, never to a site admin", ctx do
    tool = master_tool(ctx.site.id)

    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    view |> open_new() |> search(tool)
    refute has_element?(view, row(tool))
    search(view, @tool)
    assert has_element?(view, row(@tool))

    {:ok, view, _html} = open_hub(ctx.master_conn)
    view |> open_new() |> search(tool)
    assert has_element?(view, row(tool))
  end

  test "a save that names a master's tool is refused for a site admin and kept for a master",
       ctx do
    tool = master_tool(ctx.site.id)

    assert {:error, %Ash.Error.Invalid{errors: [%{field: :tools} = error]}} =
             add(ctx.site_admin, [@tool, tool], ctx.site.id)

    assert MishkaCmsCore.Test.Text.unmarked(error.message) =~ tool
    assert Ash.read!(HubMcp, tenant: ctx.site.id, authorize?: false) == []

    assert {:ok, %HubMcp{tools: tools}} = add(ctx.site_admin, [@tool], ctx.site.id)
    assert tools == [@tool]

    assert {:ok, %HubMcp{}} =
             HubMcp
             |> Ash.Changeset.for_create(
               :add,
               %{key: "masters", name: "Masters", tools: [@tool, tool]},
               actor: ctx.master,
               tenant: ctx.site.id
             )
             |> Ash.create()
  end

  test "the hub page and Everything count a master's tools for a master only", ctx do
    master = Catalog.master_only()
    tool = master_tool(ctx.site.id)

    {:ok, admin_facts} = Facts.read(ctx.site_admin, ctx.site.id, "http://localhost")
    {:ok, master_facts} = Facts.read(ctx.master, ctx.site.id, "http://localhost")

    hidden = Enum.count(Catalog.site_tools(ctx.site.id), &MapSet.member?(master, &1.name))
    assert hidden > 0
    assert master_facts.tools - admin_facts.tools == hidden

    {:ok, admin_all} = McpPage.read(ctx.site_admin, "all")
    {:ok, master_all} = McpPage.read(ctx.master, "all")

    refute Enum.any?(admin_all.tools, &(&1.name == tool))
    assert Enum.any?(master_all.tools, &(&1.name == tool))
  end
end
