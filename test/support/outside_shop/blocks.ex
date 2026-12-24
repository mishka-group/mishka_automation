# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule OutsideShop.Blocks do
  @moduledoc """
  The shop's block on Automation's Overview (#356), through the core's page parts event: how many
  products are sold out on the site of the reader. A block is drawn with the page, so it reads
  nothing from a database itself.
  """

  use Phoenix.Component

  use MishkaInstaller.Event.Hook,
    event: MishkaCmsCoreWeb.Live.Admin.PageParts.event(),
    initial: %{priority: 50}

  @impl true
  def call(%{page: "automation.overview", kind: :panel, parts: parts} = data) do
    block = %{key: "outside_shop.stock", label: "Stock", order: 10, render: {__MODULE__, :stock}}
    {:reply, %{data | parts: parts ++ [block]}}
  end

  def call(data), do: {:reply, data}

  @doc "Says how many products sold out; `context` holds the page's `site_id`, nil for a master on All sites."
  def stock(assigns) do
    ~H"""
    <section data-testid="outside-shop-stock" data-site={@context.site_id}>
      {OutsideShop.sold_out()} products are sold out
    </section>
    """
  end
end
