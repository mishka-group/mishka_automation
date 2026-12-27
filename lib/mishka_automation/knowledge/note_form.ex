# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.NoteForm do
  @moduledoc """
  The choices and the words of Knowledge's note forms and filters (#233, #234): "Add a note"
  (`MishkaAutomation.Resources.Fragments.KnowledgeNoteAdmin`), "Edit the note"
  (`MishkaAutomation.Knowledge.Page.EditForm`) and the Notes filters of the Knowledge page.

  The kinds a person picks are the note's own (`:article` for pasted text, `:chat` for a chat
  message); a link and a file come with capture (stage 8, #237), so they are shown and off. The
  kind filter groups an article and a saved web page as Articles (`"art"`), then `"chat"`,
  `"file"` and lessons (`"les"`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Knowledge.{NoteScope, Source}
  alias MishkaAutomation.KnowledgeMemory
  alias MishkaAutomation.Resources.Checks.KnowledgeReach
  alias MishkaAutomationWeb.{FormState, Pickers}

  @kinds %{
    "art" => [:article, :web_page],
    "chat" => [:chat],
    "file" => [:file],
    "les" => [:lesson]
  }
  @max_tags 6
  @max_page 48

  @doc ~s(The kind filter's words of the Notes cards: `"art"`, `"chat"`, `"file"`, `"les"`.)
  @spec kind_words() :: [String.t()]
  def kind_words, do: ~w(art chat file les)

  @doc "The most notes Knowledge's cards show at once (its `per`): 48."
  @spec max_page() :: pos_integer()
  def max_page, do: @max_page

  @doc "The note kinds a kind filter word stands for (none for an unknown word)."
  @spec kinds(String.t() | nil) :: [atom()]
  def kinds(word), do: Map.get(@kinds, word, [])

  @doc "The kind filter word a note kind is counted under."
  @spec kind_word(atom()) :: String.t()
  def kind_word(kind),
    do: Enum.find_value(@kinds, "art", fn {word, kinds} -> kind in kinds && word end)

  @doc """
  The \"What do you have?\" segments of Add a note: a link, fetched once when it is saved, a
  text, a file of the media library, read when it is saved, and a chat message.
  """
  @spec kind_options() :: [keyword()]
  def kind_options,
    do: [
      [label: gettext("A link"), value: "web_page"],
      [label: gettext("Text"), value: "article"],
      [label: gettext("A file"), value: "file"],
      [label: gettext("A chat message"), value: "chat"]
    ]

  @doc "Whether Add a note's `state` keeps a link: it asks for the link, not the text."
  @spec link?(map()) :: boolean()
  def link?(state), do: FormState.value(state, :kind, "article") == "web_page"

  @doc "Whether Add a note's `state` keeps a file: it asks for the file, not the text."
  @spec file?(map()) :: boolean()
  def file?(state), do: FormState.value(state, :kind, "article") == "file"

  @doc "Whether Add a note's `state` keeps a written text, an article or a chat message."
  @spec written?(map()) :: boolean()
  def written?(state), do: not (link?(state) or file?(state))

  @doc "\"It goes old by itself\": never, or after 30, 90 or 365 days."
  @spec old_after_options() :: [{String.t(), String.t()}]
  def old_after_options,
    do: [
      {gettext("Never"), "never"},
      {gettext("After 30 days"), "30"},
      {gettext("After 90 days"), "90"},
      {gettext("After a year"), "365"}
    ]

  @doc """
  When a note given `days` goes old by itself: `nil` for `"never"` or anything else.

      iex> MishkaAutomation.Knowledge.NoteForm.ends_at("never")
      nil
  """
  @spec ends_at(String.t()) :: DateTime.t() | nil
  def ends_at(days) when days in ~w(30 90 365),
    do: DateTime.add(DateTime.utc_now(), String.to_integer(days) * 86_400, :second)

  def ends_at(_days), do: nil

  @doc """
  The tags of a line split with commas, each trimmed, the empty and repeated ones left out.

      iex> MishkaAutomation.Knowledge.NoteForm.tags(" cms, tenancy,, cms ")
      ["cms", "tenancy"]
  """
  @spec tags(String.t() | nil) :: [String.t()]
  def tags(nil), do: []

  def tags(line),
    do:
      line
      |> String.split(",")
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))
      |> Enum.map(&String.slice(&1, 0, 60))
      |> Enum.uniq()

  @doc "The most tags \"Edit the note\" keeps."
  @spec max_tags() :: pos_integer()
  def max_tags, do: @max_tags

  @doc "The tags of `note` as the line a person edits."
  @spec tag_line(map()) :: String.t()
  def tag_line(%{tags: tags}) when is_list(tags), do: Enum.join(tags, ", ")
  def tag_line(_note), do: ""

  @doc """
  The memories the person of the form `state` may add a note to on the form's site, as choice
  cards: each its name and what it is.
  """
  @spec memory_options(map()) :: [keyword()]
  def memory_options(state), do: state |> writable_memories() |> options()

  defp options(memories) do
    Enum.map(
      memories,
      &[label: Pickers.memory_name(&1), value: &1.id, description: kind_text(&1.kind)]
    )
  end

  @doc """
  The choices of "Add a note" and of "Move the note": `memory_options/1`, and "My notebook" for a person who has none
  yet. It goes by the person's own id until the first note saved in it or moved to it makes it
  (`MishkaAutomation.Resources.Changes.KnowledgeNoteInput`,
  `MishkaAutomation.Knowledge.Page.NoteMoveForm`).
  """
  @spec add_options(map()) :: [keyword()]
  def add_options(%{current_user: %{id: person_id}} = state) do
    memories = writable_memories(state)

    case Enum.any?(memories, &(&1.origin == :person)) do
      true -> options(memories)
      false -> options(memories ++ [notebook(person_id)])
    end
  end

  def add_options(state), do: memory_options(state)

  defp notebook(person_id),
    do: %{id: person_id, name: KnowledgeMemory.notebook_name(), kind: :personal}

  @doc """
  The memories `actor` may add notes to on `site_id`, the site's first, then the projects', then
  their own, by name; a memory of a linked system keeps no notes and is left out (`MishkaAutomation.Resources.Checks.KnowledgeReach.writable/1`). One read,
  and one of their projects, which tells two of one name apart.
  """
  @spec writable(map() | nil, String.t() | nil) :: [KnowledgeMemory.t()]
  def writable(nil, _site_id), do: []
  def writable(_actor, nil), do: []

  def writable(actor, site_id) do
    linked = Enum.map(Source.linked(), & &1.source.key)

    KnowledgeMemory
    |> Ash.Query.filter(^KnowledgeReach.writable(actor))
    |> Ash.Query.filter(system not in ^linked)
    |> Ash.Query.select([:id, :name, :kind, :project_id, :origin])
    |> Ash.Query.load(project: [:slug])
    |> Ash.read!(actor: actor, tenant: site_id)
    |> Enum.sort_by(&{order(&1.kind), String.downcase(&1.name)})
  end

  defp writable_memories(state),
    do: writable(Map.get(state, :current_user), Pickers.site_id(state))

  defp order(:shared), do: 0
  defp order(:project), do: 1
  defp order(:personal), do: 2

  @doc "A memory kind as the cards say it."
  @spec kind_text(atom()) :: String.t()
  def kind_text(:shared), do: gettext("Shared with the site")
  def kind_text(:project), do: gettext("One project")
  def kind_text(:personal), do: gettext("Yours alone")

  @doc "\"How far it reaches\" for a note of a project's memory."
  @spec reach_options() :: [{String.t(), String.t()}]
  def reach_options,
    do: [{gettext("One workflow"), "workflow"}, {gettext("The whole project"), "project"}]

  @doc "Whether the memory picked on the form is a project's: then it asks how far a note reaches."
  @spec project_memory?(map()) :: boolean()
  def project_memory?(state), do: not is_nil(picked_project(state))

  @doc "Whether the form asks for one workflow: a project's memory, kept to one workflow."
  @spec one_workflow?(map()) :: boolean()
  def one_workflow?(state),
    do: project_memory?(state) and FormState.value(state, :reach, "project") == "workflow"

  @doc "The workflows of the picked memory's project, by name. One read."
  @spec workflow_options(map()) :: [{String.t(), String.t()}]
  def workflow_options(state) do
    case picked_project(state) do
      nil ->
        []

      project_id ->
        MishkaAutomation.Workflow
        |> Ash.Query.filter(project_id == ^project_id)
        |> Ash.Query.select([:id, :name])
        |> Ash.Query.sort(name: :asc)
        |> Ash.read!(actor: Map.get(state, :current_user), tenant: Pickers.site_id(state))
        |> Enum.map(&{&1.name, &1.id})
    end
  end

  defp picked_project(state) do
    case FormState.value(state, :memory_id, nil) do
      id when is_binary(id) and id != "" ->
        state
        |> writable_memories()
        |> Enum.find_value(&(&1.id == id and &1.kind == :project and &1.project_id))

      _none ->
        nil
    end
  end

  @doc "Keeps `query` to the notes of the scope `word` names, or every scope for an unknown one."
  @spec scoped(Ash.Query.t(), String.t()) :: Ash.Query.t()
  def scoped(query, word) do
    case Enum.find(NoteScope.scopes(), &(Atom.to_string(&1) == word)) do
      nil -> query
      scope -> Ash.Query.set_argument(query, :scope, scope)
    end
  end
end
