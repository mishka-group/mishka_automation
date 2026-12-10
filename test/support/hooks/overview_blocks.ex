# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.OverviewBlocks do
  @moduledoc """
  A test extension that adds a block to the Overview (`"automation.overview"`, slot `:panel`):
  it names the site of the person who reads the page, so a test sees the page's context reach it.
  """

  use Phoenix.Component

  @page "automation.overview"

  def call(%{page: @page, kind: :panel, parts: parts} = data) do
    block = %{key: "test.shipping", label: "Shipping", order: 10, render: {__MODULE__, :block}}
    {:reply, %{data | parts: parts ++ [block]}}
  end

  def call(data), do: {:reply, data}

  def block(assigns) do
    ~H"""
    <section data-testid="test-shipping-block">Shipping for {@context.site_id}</section>
    """
  end
end
