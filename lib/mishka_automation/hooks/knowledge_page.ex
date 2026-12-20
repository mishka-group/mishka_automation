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
      `"pair"` two side by side under them, `"side"` in the narrow column beside the notes,
      `"main"` the wide one, `"foot"` under them.
      `automation.knowledge.numbers` (10, top), `automation.knowledge.memories` (20, top),
      `automation.knowledge.capture` (25, pair, for a writer of Knowledge,
      `MishkaAutomationWeb.Knowledge.CaptureSection`), `automation.knowledge.find` (30, pair),
      `automation.knowledge.scopes` (40, side),
      `automation.knowledge.trail` (50, side), `automation.knowledge.notes` (60, main),
      `automation.knowledge.share` (65, foot, #235), `automation.knowledge.reads` (70, foot). A part with no area goes under them all.
    * `:header_action`: `automation.knowledge.add_source` (5, `tone: :secondary`) and
      `automation.knowledge.add_note` (10), each for a writer of Knowledge.

  One note (`automation.knowledge.note`, `MishkaAutomation.Events.knowledge_note_page/0`), each
  part given the note as `record` and `%{actor:, site_id:, record:, numbers:, blocks:}`:

    * `:tab`: `text` (10), `versions` (20, counted), `runs` (30, counted), `sharing` (40), drawn by
      `MishkaAutomationWeb.Knowledge.NoteTabs`;
    * `:header_action`, for a writer of Knowledge, by the note's state: `edit` (10), `share`
      (20, "Ask to share it wider", while it asks nothing yet), `old` or `fresh` (30), `move`
      (40), `archive` (50); an archived note shows `back` (10) alone
      (`MishkaAutomationWeb.Knowledge.NoteActions`).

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

  alias MishkaAutomationWeb.Knowledge.{CaptureSection, NoteActions, NoteTabs, Sections}

  @knowledge MishkaAutomation.Events.knowledge_page()
  @note MishkaAutomation.Events.knowledge_note_page()
  @write ["admin:dashboard:automation:knowledge:write", "admin:api:automation:knowledge:write"]

  @impl true
  def call(%{page: @knowledge, kind: :panel, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ sections()}}

  def call(%{page: @knowledge, kind: :header_action, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ knowledge_actions()}}

  def call(%{page: @note, kind: :tab, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ note_tabs()}}

  def call(%{page: @note, kind: :header_action, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ note_actions()}}

  def call(data), do: {:reply, data}

  @doc "Knowledge's own sections, in the shape `PageParts.Part` takes."
  @spec sections() :: [map()]
  def sections do
    [
      section("numbers", gettext_noop("Numbers"), 10, "top", :numbers),
      section("memories", gettext_noop("Memories"), 20, "top", :memories),
      section("capture", gettext_noop("Capture"), 25, "pair", {CaptureSection, :capture})
      |> Map.put(:permissions, @write),
      section("find", gettext_noop("Find by meaning"), 30, "pair", :find),
      section("scopes", gettext_noop("Scopes, narrow to wide"), 40, "side", :scopes),
      section("trail", gettext_noop("Nothing is overwritten"), 50, "side", :trail),
      section("notes", gettext_noop("Notes"), 60, "main", :notes),
      section("share", gettext_noop("Asking to be shared wider"), 65, "foot", :share),
      section("reads", gettext_noop("Read by runs today"), 70, "foot", :reads)
    ]
  end

  defp section(key, label, order, area, render),
    do: %{
      key: "automation.knowledge." <> key,
      label: label,
      order: order,
      area: area,
      render: drawn(render)
    }

  defp drawn({module, function}), do: {module, function}
  defp drawn(function), do: {Sections, function}

  @doc "The buttons of Knowledge's head."
  @spec knowledge_actions() :: [map()]
  def knowledge_actions,
    do: [
      %{
        key: "automation.knowledge.add_source",
        label: gettext_noop("Add a source"),
        icon: "link",
        order: 5,
        tone: :secondary,
        permissions: @write
      },
      %{
        key: "automation.knowledge.add_note",
        label: gettext_noop("Add a note"),
        icon: "plus",
        order: 10,
        permissions: @write
      }
    ]

  @doc "One note's tabs: Text, Versions (its versions), Used by runs (its runs) and Sharing."
  @spec note_tabs() :: [map()]
  def note_tabs,
    do: [
      %{key: "text", label: gettext_noop("Text"), order: 10, render: {NoteTabs, :text}},
      %{
        key: "versions",
        label: gettext_noop("Versions"),
        order: 20,
        count: {__MODULE__, :versions},
        render: {NoteTabs, :versions}
      },
      %{
        key: "runs",
        label: gettext_noop("Used by runs"),
        order: 30,
        count: {__MODULE__, :runs},
        render: {NoteTabs, :runs}
      },
      %{key: "sharing", label: gettext_noop("Sharing"), order: 40, render: {NoteTabs, :sharing}}
    ]

  @doc "The tab count of Versions: a note's versions are numbered from 1 and none is deleted."
  @spec versions(map()) :: non_neg_integer()
  def versions(%{version_number: number}) when is_integer(number), do: number
  def versions(_note), do: 0

  @doc "The tab count of Used by runs: the runs that read the note."
  @spec runs(map()) :: non_neg_integer()
  def runs(%{runs_read: count}) when is_integer(count), do: count
  def runs(_note), do: 0

  @doc """
  One note's head buttons, each for a writer of Knowledge and shown by the note's state: Edit,
  Ask to share it wider (#235), Mark it old or Mark it fresh, Move and Archive; an archived note
  shows Bring it back alone.
  """
  @spec note_actions() :: [map()]
  def note_actions,
    do: [
      note_action("edit", gettext_noop("Edit"), 10, "edit", :live?, :edit),
      note_action(
        "share",
        gettext_noop("Ask to share it wider"),
        20,
        "users",
        :may_ask?,
        :ask_share
      ),
      note_action("old", gettext_noop("Mark it old"), 30, "history", :not_old?, :ask_old),
      note_action("fresh", gettext_noop("Mark it fresh"), 30, "history", :old?, :fresh),
      note_action("move", gettext_noop("Move"), 40, "folder", :live?, :move),
      note_action("archive", gettext_noop("Archive"), 50, "trash", :live?, :ask_archive)
      |> Map.put(:tone, :danger),
      note_action("back", gettext_noop("Bring it back"), 10, "undo", :archived?, :bring_back)
    ]

  defp note_action(key, label, order, icon, shown, handle),
    do: %{
      key: key,
      label: label,
      order: order,
      icon: icon,
      permissions: @write,
      shown?: {__MODULE__, shown},
      handle: {NoteActions, handle}
    }

  @doc "Whether the page's note is not archived."
  @spec live?(map()) :: boolean()
  def live?(%{record: %{state: state}}), do: state != :archived
  def live?(_context), do: false

  @doc """
  Whether the page's note may ask to be shared wider: fresh or held, asking nothing yet, and with a
  wider place to ask for (`MishkaAutomation.Knowledge.ShareForms.ask_options/1`), so a note shared
  with the whole site offers nothing.
  """
  @spec may_ask?(map()) :: boolean()
  def may_ask?(%{record: %{state: state, open_share_id: nil} = note})
      when state in [:fresh, :needs_approval],
      do: MishkaAutomation.Knowledge.ShareForms.ask_options(note) != []

  def may_ask?(_context), do: false

  @doc "Whether the page's note is marked old."
  @spec old?(map()) :: boolean()
  def old?(%{record: %{state: :old}}), do: true
  def old?(_context), do: false

  @doc "Whether the page's note is fresh or waits for a person: it can be marked old."
  @spec not_old?(map()) :: boolean()
  def not_old?(%{record: %{state: state}}), do: state in [:fresh, :needs_approval]
  def not_old?(_context), do: false

  @doc "Whether the page's note is archived: it can be brought back."
  @spec archived?(map()) :: boolean()
  def archived?(%{record: %{state: :archived}}), do: true
  def archived?(_context), do: false
end
