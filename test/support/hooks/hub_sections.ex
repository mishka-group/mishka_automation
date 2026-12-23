# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.HubSection do
  @moduledoc """
  A test extension that adds a section to the MCP hub (`"automation.hub"`, slot `:panel`), a
  tab to One client (`"automation.hub.client"`, slot `:tab`) and a part to one tool's page
  (`"automation.tool"`, slot `:panel`): each names whom it is drawn for and
  the site, so a test sees the page's context and record reach it.
  """

  use Phoenix.Component

  def call(%{page: "automation.hub", kind: :panel, parts: parts} = data) do
    part = %{key: "test.orders", label: "Orders", order: 15, render: {__MODULE__, :section}}
    {:reply, %{data | parts: parts ++ [part]}}
  end

  def call(%{page: "automation.hub.client", kind: :tab, parts: parts} = data) do
    part = %{key: "orders", label: "Orders", order: 40, render: {__MODULE__, :tab}}
    {:reply, %{data | parts: parts ++ [part]}}
  end

  def call(%{page: "automation.tool", kind: :panel, parts: parts} = data) do
    part = %{key: "test.tool_orders", label: "Orders", order: 20, render: {__MODULE__, :tool}}
    {:reply, %{data | parts: parts ++ [part]}}
  end

  def call(data), do: {:reply, data}

  def tool(assigns) do
    ~H"""
    <section data-testid="test-tool-orders">Orders that called {@record.name}</section>
    """
  end

  def section(assigns) do
    ~H"""
    <section data-testid="test-orders-section">
      Orders the agent placed for {@context.actor.email} on {@context.site_id || "every site"}
    </section>
    """
  end

  def tab(assigns) do
    ~H"""
    <section data-testid="test-orders-tab">Orders of {@record.name}</section>
    """
  end
end

defmodule MishkaAutomation.Test.Hooks.HubMcpTabs do
  @moduledoc """
  A test plugin on `"dashboard:page_parts"` that changes the tabs of one MCP
  (`"automation.hub.mcp"`): it adds Orders, hides Rules and moves Connect to the front.
  """

  use Phoenix.Component

  def call(%{page: "automation.hub.mcp", kind: :tab, parts: parts} = data) do
    orders = %{key: "orders", label: "Orders", order: 25, render: {__MODULE__, :tab}}

    tabs =
      parts
      |> Enum.reject(&(&1.key == "rules"))
      |> Enum.map(&((&1.key == "connect" && %{&1 | order: 5}) || &1))

    {:reply, %{data | parts: [orders | tabs]}}
  end

  def call(data), do: {:reply, data}

  def tab(assigns) do
    ~H"""
    <section data-testid="test-mcp-orders">
      Orders made through {@record.name}, for {@context.actor.email}
    </section>
    """
  end
end

defmodule MishkaAutomation.Test.Hooks.HubSectionsHidden do
  @moduledoc """
  A test plugin on `"hub:sections"` that hides the hub's Servers section and moves its call log
  first.
  """

  def call(%{sections: sections} = data) do
    kept = Enum.reject(sections, &(&1.key == "automation.hub.servers"))
    {calls, rest} = Enum.split_with(kept, &(&1.key == "automation.hub.calls"))
    {:reply, %{data | sections: calls ++ rest}}
  end
end
