# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.TrustBlocks do
  @moduledoc """
  A test extension that adds a spend block to Trust and budgets (`"automation.trust"`, slot
  `:panel`): it names the site of the person who reads the page, so a test sees the page's context
  reach it.
  """

  use Phoenix.Component

  @page "automation.trust"

  def call(%{page: @page, kind: :panel, parts: parts} = data) do
    block = %{key: "test.carbon", label: "Carbon", order: 10, render: {__MODULE__, :block}}
    {:reply, %{data | parts: parts ++ [block]}}
  end

  def call(data), do: {:reply, data}

  def block(assigns) do
    ~H"""
    <section data-testid="test-carbon-block">Carbon for {@context.site_id}</section>
    """
  end
end
