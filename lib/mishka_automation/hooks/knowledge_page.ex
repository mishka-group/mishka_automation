# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.KnowledgePage do
  @moduledoc """
  The Knowledge pages' own parts (#233, #234), registered on `"dashboard:page_parts"`
  (`MishkaCmsCoreWeb.Live.Admin.PageParts`) like any other extension's, so an extension adds a
  section, a tab or a button to them the same way, and hides or reorders Knowledge's own on
  `"knowledge:sections"` (`MishkaAutomation.Events.knowledge_sections/0`).

  Knowledge (`automation.knowledge`, `MishkaAutomation.Events.knowledge_page/0`):

    * `:panel`, each a section of the page drawn with the page's context
      (`MishkaAutomationWeb.Knowledge.Sections`); its `area` places it: `"top"` across the page,
      `"side"` in the narrow column beside the notes, `"main"` the wide one, `"foot"` under them.
      `automation.knowledge.numbers` (10, top), `automation.knowledge.memories` (20, top),
      `automation.knowledge.find` (30, top), `automation.knowledge.scopes` (40, side),
      `automation.knowledge.trail` (50, side), `automation.knowledge.notes` (60, main),
      `automation.knowledge.reads` (70, foot). A part with no area goes under them all.
    * `:header_action`: `automation.knowledge.add_note` (10, for a writer of Knowledge).

  An extension's own section:

      defmodule MyExtension.KnowledgeTile do
        use MishkaInstaller.Event.Hook, event: "dashboard:page_parts", initial: %{priority: 50}

        @impl true
        def call(%{page: "automation.knowledge", kind: :panel, parts: parts} = data),
          do: {:reply, %{data | parts: parts ++ [%{key: "my_extension.tile", label: "Tile", order: 15, area: "top", render: {MyExtension.Tile, :render}}]}}

        def call(data), do: {:reply, data}
      end

  `render` is called with `part`, `id` and the page's `context` (see `Sections`).
  """

  use MishkaInstaller.Event.Hook, event: "dashboard:page_parts", initial: %{priority: 10}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Knowledge.Sections

  @knowledge MishkaAutomation.Events.knowledge_page()
  @write ["admin:dashboard:automation:knowledge:write", "admin:api:automation:knowledge:write"]

  @impl true
  def call(%{page: @knowledge, kind: :panel, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ sections()}}

  def call(%{page: @knowledge, kind: :header_action, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ knowledge_actions()}}

  def call(data), do: {:reply, data}

  @doc "Knowledge's own sections, in the shape `PageParts.Part` takes."
  @spec sections() :: [map()]
  def sections do
    [
      section("numbers", gettext_noop("Numbers"), 10, "top", :numbers),
      section("memories", gettext_noop("Memories"), 20, "top", :memories),
      section("find", gettext_noop("Find by meaning"), 30, "top", :find),
      section("scopes", gettext_noop("Scopes, narrow to wide"), 40, "side", :scopes),
      section("trail", gettext_noop("Nothing is overwritten"), 50, "side", :trail),
      section("notes", gettext_noop("Notes"), 60, "main", :notes),
      section("reads", gettext_noop("Read by runs today"), 70, "foot", :reads)
    ]
  end

  defp section(key, label, order, area, render),
    do: %{
      key: "automation.knowledge." <> key,
      label: label,
      order: order,
      area: area,
      render: {Sections, render}
    }

  @doc "The buttons of Knowledge's head."
  @spec knowledge_actions() :: [map()]
  def knowledge_actions,
    do: [
      %{
        key: "automation.knowledge.add_note",
        label: gettext_noop("Add a note"),
        icon: "plus",
        order: 10,
        permissions: @write
      }
    ]
end
