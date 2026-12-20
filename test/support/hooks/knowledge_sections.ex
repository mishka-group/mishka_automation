# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.KnowledgeTile do
  @moduledoc """
  A test extension that adds a section to Knowledge (`"automation.knowledge"`, kind `:panel`,
  area `"top"`) naming the site it is drawn for, so a test sees the page's context reach it.
  """

  use Phoenix.Component

  def call(%{page: "automation.knowledge", kind: :panel, parts: parts} = data) do
    part = %{
      key: "test.knowledge_tile",
      label: "Shop notes",
      order: 15,
      area: "top",
      render: {__MODULE__, :tile}
    }

    {:reply, %{data | parts: parts ++ [part]}}
  end

  def call(data), do: {:reply, data}

  def tile(assigns) do
    ~H"""
    <section data-testid="test-knowledge-tile">Notes the shop wrote on {@context.site_id}</section>
    """
  end
end

defmodule MishkaAutomation.Test.Hooks.KnowledgeSectionsHidden do
  @moduledoc "A test plugin on `\"knowledge:sections\"` that hides Knowledge's trail."

  def call(%{sections: sections} = data),
    do:
      {:reply,
       %{data | sections: Enum.reject(sections, &(&1.key == "automation.knowledge.trail"))}}
end
