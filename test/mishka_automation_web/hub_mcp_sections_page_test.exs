# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubMcpSectionsPageTest do
  @moduledoc """
  An MCP of whole sections on the pages (ADR 0035): its "Made here" row, its own page and the
  key form count the tools it holds, the same number an agent on it is offered
  (`MishkaAutomation.Hub.Catalog.for/2`), and say how they are sent.
  """
  use MishkaAutomation.Test.HubPageCase

  import MishkaAutomation.Test.HubLua, only: [caller: 3]

  alias MishkaAutomation.Hub.Catalog
  alias MishkaAutomation.Hub.Page.{Facts, McpPage}
  alias MishkaAutomation.Test.Hub

  setup ctx do
    mcp =
      Hub.hub_mcp!(
        key: "builder-all",
        tools: [],
        apps: [:mishka_cms_builder],
        reads_only: false,
        actor: ctx.master,
        tenant: ctx.site.id
      )

    %{mcp: mcp}
  end

  defp offered(ctx, user),
    do:
      user
      |> caller(ctx.site.id, group: "builder-all", read_only: false)
      |> Catalog.for("builder-all")

  test "its row and its page count what an agent on it is offered", ctx do
    offered = offered(ctx, ctx.master)
    assert offered != []
    count = length(offered)

    {:ok, view, _html} = open_hub(ctx.master_conn)

    assert has_element?(
             view,
             "[data-testid=hub-mcp-row][data-key=builder-all] [data-testid=hub-mcp-tools][data-count='#{count}'][data-mode]"
           )

    assert {:ok, %{tools: tools}} = McpPage.read(ctx.master, "builder-all")
    assert MapSet.new(tools, & &1.name) == MapSet.new(offered, & &1.name)
  end

  test "a read only one counts, lists and offers only the tools that read", ctx do
    Hub.hub_mcp!(
      key: "builder-reads",
      tools: [],
      apps: [:mishka_cms_builder],
      reads_only: true,
      actor: ctx.master,
      tenant: ctx.site.id
    )

    offered =
      ctx.master
      |> caller(ctx.site.id, group: "builder-reads", read_only: false)
      |> Catalog.for("builder-reads")

    assert offered != []
    assert Enum.all?(offered, &(&1.risk == :read))
    assert length(offered) < length(offered(ctx, ctx.master))

    {:ok, view, _html} = open_hub(ctx.master_conn)

    assert has_element?(
             view,
             "[data-testid=hub-mcp-row][data-key=builder-reads] [data-testid=hub-mcp-tools][data-count='#{length(offered)}']"
           )

    assert {:ok, %{tools: tools}} = McpPage.read(ctx.master, "builder-reads")
    assert MapSet.new(tools, & &1.name) == MapSet.new(offered, & &1.name)

    [option] =
      Enum.filter(Facts.group_options(ctx.site.id, ctx.master), &(&1[:value] == "builder-reads"))

    assert MishkaCmsCore.Test.Text.unmarked(option[:label]) =~ "#{length(offered)} tools"
  end

  test "the key form counts it the same", ctx do
    count = length(offered(ctx, ctx.master))

    [option] =
      Enum.filter(Facts.group_options(ctx.site.id, ctx.master), &(&1[:value] == "builder-all"))

    assert MishkaCmsCore.Test.Text.unmarked(option[:label]) =~ "#{count} tools"
  end
end
