# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.KnowledgePartsTest do
  @moduledoc "Knowledge's own sections keep the contract another extension's parts keep."
  use MishkaCmsCore.Test.PagePartsCase,
    plugin: MishkaAutomation.Hooks.KnowledgePage,
    page: "automation.knowledge",
    kind: :panel,
    own: true
end

defmodule MishkaAutomationWeb.KnowledgePagePluginTest do
  @moduledoc """
  Another extension adds a section to Knowledge (#233) through the test kit
  (`MishkaAutomation.Test.KnowledgePageCase`), and hides one of Knowledge's own on
  `"knowledge:sections"`.
  """

  use MishkaAutomation.Test.KnowledgePageCase, plugin: MishkaAutomation.Test.Hooks.KnowledgeTile

  test "the extension's section is drawn for a master and a site admin, with the site", ctx do
    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      {:ok, view, _html} = open_knowledge(conn)
      assert has_element?(view, "[data-testid=test-knowledge-tile]", ctx.site.id)
    end
  end

  test "a plugin on knowledge:sections hides Knowledge's own trail", ctx do
    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)
    assert has_element?(view, "[data-testid=knowledge-trail]")

    :ok = plug_in("knowledge:sections", MishkaAutomation.Test.Hooks.KnowledgeSectionsHidden)
    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)
    refute has_element?(view, "[data-testid=knowledge-trail]")
    assert has_element?(view, "[data-testid=test-knowledge-tile]")
  end
end
