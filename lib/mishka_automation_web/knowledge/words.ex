# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Knowledge.Words do
  @moduledoc """
  How Knowledge's pages (#233, #234) say a note and a memory, as the boards Knowledge and Note
  draw them: a kind's icon and colours, a state's pill, a scope in a line ("Project · Content"),
  a memory's kind pill and tile, and the counts' words ("3,912 notes", "read in 4 runs").
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.Share
  alias MishkaAutomation.SiteClock
  alias MishkaCmsCore.Runtime.States.SiteState

  @kinds %{
    article: %{icon: "doc", tile: "bg-[#fbf0e3] text-[#8a5a00]", label: gettext_noop("Article")},
    web_page: %{
      icon: "globe",
      tile: "bg-[#eef1fb] text-[#3d55b8]",
      label: gettext_noop("Article")
    },
    chat: %{icon: "chat", tile: "bg-[#e9f6ef] text-[#177a53]", label: gettext_noop("Chat")},
    file: %{icon: "copy", tile: "bg-[#eef1fb] text-[#3d55b8]", label: gettext_noop("File")},
    lesson: %{icon: "spark", tile: "bg-[#eeedfb] text-[#4f4bcc]", label: gettext_noop("Lesson")}
  }

  @states %{
    fresh: %{label: gettext_noop("Fresh"), pill: "bg-[#edf7f1] text-[#177a53]", tone: :ok},
    old: %{label: gettext_noop("Marked old"), pill: "bg-[#f2f1ec] text-[#5c5a54]", tone: :mute},
    needs_approval: %{
      label: gettext_noop("Needs approval"),
      pill: "bg-[#fdf3dc] text-[#8a5a00]",
      tone: :warn
    },
    private: %{label: gettext_noop("Private"), pill: "bg-[#f2f1fc] text-[#4f4bcc]", tone: :info},
    archived: %{label: gettext_noop("Archived"), pill: "bg-[#f2f1ec] text-[#5c5a54]", tone: :mute}
  }

  @memory_kinds %{
    shared: %{
      pill: "bg-[#edf7f1] text-[#177a53]",
      tile: "bg-[#e9f6ef] text-[#177a53]",
      icon: "globe"
    },
    project: %{
      pill: "bg-[#f2f1fc] text-[#4f4bcc]",
      tile: "bg-[#eeedfb] text-[#4f4bcc]",
      icon: "flow"
    },
    personal: %{
      pill: "bg-[#fbf0e3] text-[#8a5a00]",
      tile: "bg-[#fbf0e3] text-[#8a5a00]",
      icon: "user"
    }
  }

  @doc "A note kind's icon, tile colours and word."
  @spec kind(atom()) :: %{icon: String.t(), tile: String.t(), label: String.t()}
  def kind(kind) do
    entry = Map.get(@kinds, kind, @kinds.article)
    %{entry | label: translate(entry.label)}
  end

  @doc """
  A note's pill: its state, and "Private" for a fresh note of someone's own (the board's word).
  """
  @spec state(map()) :: %{label: String.t(), pill: String.t(), tone: atom()}
  def state(%{state: :fresh, scope: :personal}), do: state_entry(:private)
  def state(%{state: state}), do: state_entry(state)

  defp state_entry(key) do
    entry = Map.get(@states, key, @states.fresh)
    %{entry | label: translate(entry.label)}
  end

  @doc "A memory kind's pill and tile colours and icon."
  @spec memory_kind(atom()) :: map()
  def memory_kind(kind), do: Map.get(@memory_kinds, kind, @memory_kinds.shared)

  @doc "A memory kind as its pill says it."
  @spec memory_kind_text(atom()) :: String.t()
  def memory_kind_text(:shared), do: gettext("Shared with the site")
  def memory_kind_text(:project), do: gettext("One project")
  def memory_kind_text(:personal), do: gettext("Yours alone")

  @doc "A scope's own name, as the rings and \"Looked in\" say it."
  @spec scope_name(atom()) :: String.t()
  def scope_name(:site), do: gettext("Site")
  def scope_name(:project), do: gettext("Project")
  def scope_name(:repository), do: gettext("Repository")
  def scope_name(:workflow), do: gettext("Workflow")
  def scope_name(:run), do: gettext("Run")
  def scope_name(:step), do: gettext("Step")
  def scope_name(:personal), do: gettext("Yours alone")
  def scope_name(_scope), do: gettext("Site")

  @doc """
  Where a note reaches, in a line: "Site · <site>", "Project · <project>", "Workflow ·
  <workflow>", "Repository · <repository>", "Run · <workflow>", "Step · <step>" or "Yours alone". Reads only what the note
  carries (its project and workflow loaded) and the site's cached name.
  """
  @spec scope_line(map()) :: String.t()
  def scope_line(%{scope: :personal}), do: gettext("Yours alone")
  def scope_line(%{scope: :site} = note), do: with_name(:site, site_name(note.site_id))
  def scope_line(%{scope: :project} = note), do: with_name(:project, name(note, :project))

  def scope_line(%{scope: scope} = note) when scope in [:workflow, :run],
    do: with_name(scope, name(note, :workflow))

  def scope_line(%{scope: :repository} = note), do: with_name(:repository, note.about_repository)
  def scope_line(%{scope: :step} = note), do: with_name(:step, note.step_id)
  def scope_line(_note), do: gettext("Site")

  defp with_name(scope, nil), do: scope_name(scope)
  defp with_name(scope, name), do: scope_name(scope) <> " · " <> name

  defp name(note, relationship) do
    case Map.get(note, relationship) do
      %{name: name} when is_binary(name) -> name
      _not_loaded -> nil
    end
  end

  @doc "A site's name, from the cached sites, or none."
  @spec site_name(String.t() | nil) :: String.t() | nil
  def site_name(nil), do: nil

  def site_name(site_id) do
    case SiteState.get(site_id) do
      {:ok, %{name: name}} when is_binary(name) -> name
      _gone -> nil
    end
  end

  @doc ~S"""
  How many notes a memory holds: "no notes yet", "1 note", "3,912 notes".

      iex> MishkaAutomationWeb.Knowledge.Words.notes(3912)
      "3,912 notes"
  """
  @spec notes(non_neg_integer() | nil) :: String.t()
  def notes(count) when count in [nil, 0], do: gettext("no notes yet")

  def notes(count),
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 note}}\n* {{{$count} notes}}",
        count: count
      )

  @doc ~S"""
  How many records a memory of a linked system searches where they are: "no pages yet", "1 page",
  "318 pages".
  """
  @spec pages(non_neg_integer() | nil) :: String.t()
  def pages(count) when count in [nil, 0], do: gettext("no pages yet")

  def pages(count),
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 page}}\n* {{{$count} pages}}",
        count: count
      )

  @doc ~S"""
  How many runs read a note: "not read yet", "read in 1 run", "read in 14 runs".
  """
  @spec runs_read(non_neg_integer() | nil) :: String.t()
  def runs_read(count) when count in [nil, 0], do: gettext("not read yet")

  def runs_read(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{read in 1 run}}\n* {{read in {$count} runs}}",
        count: count
      )

  @doc "The height in pixels of each bar of a card's 14-day chart (2 to 16), as tall as it is against the top."
  @spec bars([non_neg_integer()] | nil) :: [pos_integer()]
  def bars(finds) when is_list(finds) and finds != [] do
    top = Enum.max([1 | finds])
    Enum.map(finds, &(div(&1 * 14, top) + 2))
  end

  def bars(_finds), do: List.duplicate(2, 14)

  ## Who kept a note, and its share requests

  @doc """
  Where a note came from, for its Source and its page's sub line: its own source line, else who
  kept it: a workflow's step, an agent in a workflow's run, an agent over the MCP hub, or a person
  by hand.
  """
  @spec source(map()) :: String.t()
  def source(%{source: source}) when is_binary(source) and source != "", do: source
  def source(%{added_through: :workflow}), do: gettext("Kept by a workflow's step")

  def source(%{added_through: :agent, added_in_run_id: run_id}) when is_binary(run_id),
    do: gettext("Kept by an agent in a workflow's run")

  def source(%{added_through: :agent}), do: gettext("Kept by an agent over the MCP hub")
  def source(_note), do: gettext("Added by hand")

  @doc """
  Who kept a note: the workflow whose run kept it (loaded as `added_in_run.workflow`), an agent
  as its person, with the workflow when it ran in one, or the person. A note that is its person's own
  names the agent and its key or sign-in too (`added_by_agent`): nobody else reads that note.
  """
  @spec kept_by(map()) :: String.t()
  def kept_by(%{added_through: :workflow} = note) do
    case note do
      %{added_in_run: %{workflow: %{name: name}}} when is_binary(name) ->
        gettext("the workflow {$name}", name: name)

      _other ->
        gettext("a workflow")
    end
  end

  def kept_by(%{added_through: :agent, added_in_run_id: run_id} = note) when is_binary(run_id) do
    person = person(note.added_by_text)

    case note do
      %{added_in_run: %{workflow: %{name: name}}} when is_binary(name) ->
        gettext("an agent in a run of {$name}, as {$person}", name: name, person: person)

      _other ->
        gettext("an agent in a workflow's run, as {$person}", person: person)
    end
  end

  def kept_by(%{added_through: :agent, scope: :personal, added_by_agent: "" <> agent} = note),
    do:
      gettext("{$agent} as {$person}",
        agent: agent,
        person: person(note.added_by_text)
      )

  def kept_by(%{added_through: :agent} = note),
    do: gettext("an agent as {$person}", person: person(note.added_by_text))

  def kept_by(note), do: person(note.added_by_text)

  defp person(name) when is_binary(name) and name != "", do: name
  defp person(_none), do: gettext("someone")

  @doc "What a person is told before they ask to share a note, wherever they ask."
  @spec share_reads() :: String.t()
  def share_reads, do: gettext("The people who decide will read this note.")

  @doc """
  Who reads the note of an open `request` while it waits: the person picked to decide, or whoever may
  share notes. Nil when nobody but its owner reads it, since they have not asked by their own hand.
  """
  @spec share_readers(map()) :: String.t() | nil
  def share_readers(%{owner_asked: false, from: %{"scope" => "personal"}}), do: nil

  def share_readers(%{decider_text: name}) when is_binary(name) and name != "",
    do: gettext("{$person} can read it on its card until it is decided.", person: name)

  def share_readers(_request),
    do: gettext("Whoever may share notes can read it on its card until it is decided.")

  @doc "Who decides an open `request`: the person picked, else anyone who may share notes."
  @spec share_decider(map()) :: String.t()
  def share_decider(%{decider_text: name}) when is_binary(name) and name != "", do: name
  def share_decider(_request), do: gettext("A person who may share notes")

  @doc "Why the open `request` waits with nobody who may decide it, or nil."
  @spec share_unasked(map()) :: String.t() | nil
  def share_unasked(%{owner_asked: false, note_scope: :personal}),
    do: gettext("Its owner has not asked to share it, so nobody else can read it.")

  def share_unasked(_request), do: nil

  @doc "A request's title: its note's, for who may read it; \"A note\" for anyone else."
  @spec share_title(map()) :: String.t()
  def share_title(%{note_title: title}) when is_binary(title), do: title
  def share_title(%{note: %{title: title}}) when is_binary(title), do: title
  def share_title(_request), do: gettext("A note")

  @doc """
  Where a request came from, its line under the title: asked by a person and who decides, kept
  narrow by its writer, held for a person, the draft a lesson was kept from, a move that waits, or
  back on its look-again date.
  """
  @spec share_from(map()) :: String.t()
  def share_from(%{again: again}) when is_integer(again) and again > 0,
    do: gettext("Shared before, and its look-again date came")

  def share_from(%{origin: :asked} = request),
    do:
      gettext("Asked by {$person} · {$decider} decides",
        person: person(request.asked_by_text),
        decider: decider(request)
      )

  def share_from(%{origin: :held} = request),
    do:
      gettext("Kept by {$who} · {$why}",
        who: through(request),
        why: request.why || gettext("it waits for a person")
      )

  def share_from(%{origin: :lesson, why: why}) when is_binary(why), do: why

  def share_from(%{origin: :moved} = request),
    do:
      gettext("{$person} asked to move it to a wider memory",
        person: person(request.asked_by_text)
      )

  def share_from(request),
    do:
      gettext("Kept by {$who} at {$time}, for them alone until a person decides",
        who: through(request),
        time: SiteClock.text(request.inserted_at, "%H:%M")
      )

  @doc "Who decides a request: the person picked, or anyone who may share notes."
  @spec decider(map()) :: String.t()
  def decider(%{decider_text: name}) when is_binary(name) and name != "", do: name
  def decider(_request), do: gettext("a person who may share notes")

  defp through(%{asked_through: :workflow}), do: gettext("a workflow")

  defp through(%{asked_through: :agent} = request),
    do: gettext("an agent as {$person}", person: person(request.asked_by_text))

  defp through(request), do: person(request.asked_by_text)

  @doc """
  Where a request found its note: Out of search for a held one, else its scope's name. A lesson
  names the scope it is for, though no step reads it before a person approves it.
  """
  @spec share_now(map()) :: String.t()
  def share_now(%{origin: :lesson, from: %{"scope" => "project"}}), do: scope_name(:project)
  def share_now(%{origin: :lesson}), do: scope_name(:workflow)

  def share_now(%{from: from}) do
    case MishkaAutomation.Knowledge.Share.restore(from || %{}) do
      %{state: :needs_approval} -> gettext("Out of search")
      %{scope: scope} when is_atom(scope) and not is_nil(scope) -> scope_name(scope)
      _none -> gettext("Out of search")
    end
  end

  @doc """
  Where a request asks to go: its scope's name, with the memory's for a move; for a lesson that asks for its
  project, the workflows of it.
  """
  @spec share_want(map()) :: String.t()
  def share_want(%{origin: :lesson, to_scope: :project, note_project_name: name})
      when is_binary(name),
      do: gettext("All {$project} workflows", project: name)

  def share_want(%{origin: :moved, to_memory_name: name} = request) when is_binary(name),
    do: scope_name(request.to_scope) <> " · " <> name

  def share_want(request), do: scope_name(request.to_scope)

  @doc """
  What an open or answered request asks for its note, in a sentence: "shared with the project", "kept
  for its owner alone", "moved to Team memory", "shared with all Orders workflows".
  """
  @spec share_asked(map()) :: String.t()
  def share_asked(%{origin: :lesson, to_scope: :project, note_project_name: name})
      when is_binary(name),
      do: gettext("shared with all {$project} workflows", project: name)

  def share_asked(%{origin: :moved, to_memory_name: name}) when is_binary(name),
    do: gettext("moved to {$memory}", memory: name)

  def share_asked(request), do: Share.shared(request.to_scope)

  defp translate(text), do: Gettext.dgettext(MishkaCmsCore.Gettext, "default", text)
end
