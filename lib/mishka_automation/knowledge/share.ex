# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Share do
  @moduledoc """
  How far a note may reach and how a share request moves it (#235, the boards Knowledge and
  Note): nothing reaches wider until a person says so.

  ## The ladder

  A note's place is its memory and its scope, narrow to wide: `:personal` (its owner alone),
  `:step`, `:run`, `:workflow`, `:repository`, `:project`, `:site`. A note that waits for a person
  (`:needs_approval`) is found by nobody: its place in a request is `:held`, below them all.

  The places a note may ask for (`targets/3`) are those wider than its own whose ids it carries:
  "This run" needs its run, "The workflow" its workflow, "The project" a project (its own, or the
  memory's), and "The whole site" is the memory itself when it is shared, else the site's own
  memory (`KnowledgeMemory` of origin `:site`), which is a move.

  **A lesson** (#338) also reaches "This step": the step whose answer was judged, in every run of its
  workflow. Its step and its workflow are what it is about (`about_step_id`, `about_workflow_id`),
  which it carries wherever it is. One that came from work on a repository reaches "This repository"
  too (`about_repository`): the coding tasks of its project on it, and no AI step.

  A person who decides picks any place up to the one asked, never wider (`options/5`); a request
  to move to another memory offers that place alone. A lesson asks for its project, and may be let
  reach the whole site too, since nobody chose the place it asks for. "Keep narrow" leaves the note where the
  request found it (`from`), and Undo of an approval puts it back there.

  ## What asks by itself

  `narrow/3` keeps a new note narrow when it asks for the whole site and its writer may not share
  notes (`may_share?/1`): a run's note stays its workflow's, anyone else's stays theirs alone. A
  note a memory or a plugin holds waits held (`MishkaAutomation.Knowledge.BeforeSave`); each opens
  a request in the note's own transaction (`MishkaAutomation.Resources.Changes.KnowledgeShareOpen`).

  ## Events and telemetry

  `"knowledge:share:asked"` and `"knowledge:share:decided"` (`opened/2`, `decided/2`), plain hooks
  handed `%{request:, note_id:, site_id:, from:, to:, answer:}` after the request is kept, so a
  plugin tells someone or opens a card of its own; what it answers changes nothing.

  `[:mishka_cms, :automation_knowledge, :share, :asked]` and `[..., :share, :decided]`,
  `%{count: 1}`, with `:site_id`, `:from`, `:to` (scopes) and `:answer` (`:open`, `:approved`,
  `:kept_narrow`, `:taken_back`, `:undone`, `:again`). No event carries a title, a reason or a
  name.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Events
  alias MishkaAutomation.Knowledge.NoteScope
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaInstaller.Event.Hook

  @ladder [:personal, :step, :run, :workflow, :repository, :project, :site]
  @offered [:step, :run, :workflow, :repository, :project, :site]
  @sharers [
    "admin:dashboard:automation:knowledge:share",
    "admin:api:automation:knowledge:share"
  ]
  @asked_event [:mishka_cms, :automation_knowledge, :share, :asked]
  @decided_event [:mishka_cms, :automation_knowledge, :share, :decided]
  @place_keys [
    :memory_id,
    :scope,
    :project_id,
    :workflow_id,
    :run_id,
    :step_id,
    :owner_id,
    :state
  ]

  @typedoc "A place a note may reach: its scope and the memory that holds it there."
  @type target :: %{
          required(:scope) => atom(),
          required(:memory_id) => String.t(),
          optional(:name) => String.t()
        }

  @doc "The permissions that decide a share request."
  @spec sharers() :: [String.t()]
  def sharers, do: @sharers

  @doc "Whether `actor` may decide a share request, so a note of theirs needs no one else's yes."
  @spec may_share?(map() | nil) :: boolean()
  def may_share?(nil), do: false
  def may_share?(actor), do: AccessPermissions.match?(actor, %{}, permissions: @sharers)

  @doc "Whether `note` is one person's own: nobody else reads it until they ask to share it."
  @spec own?(map()) :: boolean()
  def own?(%{scope: :personal, owner_id: owner_id}), do: is_binary(owner_id)
  def own?(_note), do: false

  @doc """
  How wide a scope reads, `:held` (found by nobody) first.

      iex> MishkaAutomation.Knowledge.Share.rank(:held) < MishkaAutomation.Knowledge.Share.rank(:personal)
      true
      iex> MishkaAutomation.Knowledge.Share.rank(:site) > MishkaAutomation.Knowledge.Share.rank(:project)
      true
  """
  @spec rank(atom()) :: integer()
  def rank(:held), do: -1
  def rank(scope), do: Enum.find_index(@ladder, &(&1 == scope)) || 0

  @doc """
  The places `note` (in `memory`) may ask to reach, narrow first: every scope wider than its own
  whose ids it carries. `site_memory_id` is the site's own memory, for "The whole site" from a
  memory that is not shared.
  """
  @spec targets(map(), map(), String.t() | nil) :: [target()]
  def targets(note, memory, site_memory_id) do
    from = from_rank(note)

    for scope <- @offered,
        rank(scope) > from,
        target = target(note, memory, scope, site_memory_id),
        do: target
  end

  defp from_rank(%{state: :needs_approval}), do: rank(:held)
  defp from_rank(%{scope: scope}), do: rank(scope)

  defp target(%{kind: :lesson, about_step_id: id}, %{kind: kind} = memory, :step, _site)
       when kind != :personal and is_binary(id),
       do: %{scope: :step, memory_id: memory.id}

  defp target(%{run_id: id}, %{kind: kind} = memory, :run, _site)
       when kind != :personal and is_binary(id),
       do: %{scope: :run, memory_id: memory.id}

  defp target(%{workflow_id: id}, %{kind: kind} = memory, :workflow, _site)
       when kind != :personal and is_binary(id),
       do: %{scope: :workflow, memory_id: memory.id}

  defp target(%{kind: :lesson, about_repository: name} = note, memory, :repository, site)
       when is_binary(name) do
    with %{} = project <- target(note, memory, :project, site),
         do: %{project | scope: :repository}
  end

  defp target(_note, %{kind: :project} = memory, :project, _site),
    do: %{scope: :project, memory_id: memory.id}

  defp target(%{project_id: id}, %{kind: :shared} = memory, :project, _site) when is_binary(id),
    do: %{scope: :project, memory_id: memory.id}

  defp target(_note, %{kind: :shared} = memory, :site, _site),
    do: %{scope: :site, memory_id: memory.id}

  defp target(_note, _memory, :site, site_memory_id) when is_binary(site_memory_id),
    do: %{scope: :site, memory_id: site_memory_id}

  defp target(_note, _memory, _scope, _site), do: nil

  @doc """
  The places a person who decides `request` may pick, narrow first: any the note could ask for
  from where the request found it, up to the one asked and never wider; a move to another memory
  offers that place alone. `note` and `memory` are where the note is now.

  A request for the whole site of a note no project holds also offers the projects of whoever
  asked, each a move to that project's memory, between where it is and the whole site:
  `projects` answers those memories (`%{id:, name:}`, of the note's site), called only then.
  """
  @spec options(map(), map(), map(), String.t() | nil, (-> [map()])) :: [target()]
  def options(request, note, memory, site_memory_id, projects \\ fn -> [] end)

  def options(%{origin: :moved} = request, _note, _memory, _site, _projects),
    do: [asked(request)]

  # A lesson reaches as far as the person who approves it says, whatever it asked for.
  def options(%{origin: :lesson} = request, note, memory, site_memory_id, _projects) do
    note
    |> Map.merge(Map.take(restore(request.from), [:scope, :state | NoteScope.ids()]))
    |> targets(memory, site_memory_id)
  end

  def options(request, note, memory, site_memory_id, projects) do
    asked = asked(request)
    from = restore(request.from)

    narrower =
      note
      |> Map.merge(Map.take(from, [:scope, :state | NoteScope.ids()]))
      |> targets(memory, site_memory_id)
      |> Enum.filter(&(rank(&1.scope) <= rank(asked.scope)))
      |> Enum.reject(&(&1.scope == asked.scope))

    narrower ++
      moves(asked, narrower, memory, projects) ++
      [asked]
  end

  defp moves(%{scope: :site}, narrower, memory, projects) do
    case Enum.any?(narrower, &(&1.scope == :project)) do
      true ->
        []

      false ->
        for %{id: id, name: name} <- projects.(),
            id != memory.id,
            do: %{scope: :project, memory_id: id, name: name}
    end
  end

  defp moves(_asked, _narrower, _memory, _projects), do: []

  @doc """
  How a form names `target`: its scope (`"project"`), or `"project:<memory id>"` for a move to
  one project's memory among several (`options/5`).

      iex> MishkaAutomation.Knowledge.Share.value(%{scope: :site, memory_id: "m"})
      "site"
      iex> MishkaAutomation.Knowledge.Share.value(%{scope: :project, memory_id: "m", name: "Docs"})
      "project:m"
  """
  @spec value(target()) :: String.t()
  def value(%{scope: :project, memory_id: id, name: _name}), do: "project:" <> id
  def value(%{scope: scope}), do: Atom.to_string(scope)

  @doc "The place `request` asks for."
  @spec asked(map()) :: target()
  def asked(request), do: %{scope: request.to_scope, memory_id: request.to_memory_id}

  @doc """
  Whether `scope` is one `request` offers (`options/5`), as a person picks it on the form
  (`value/1`).
  """
  @spec offered?([target()], atom() | String.t() | nil) :: target() | nil
  def offered?(options, scope) when is_binary(scope),
    do: Enum.find(options, &(value(&1) == scope))

  def offered?(options, scope) when is_atom(scope), do: Enum.find(options, &(&1.scope == scope))

  @doc """
  The attributes that put `note` at `target` (in `memory`, the target's memory): its memory, its
  scope, the ids its scope keeps (a project memory's project for its project scope), fresh, and
  no owner unless it stays personal (a held note of a notebook stays its owner's).
  """
  @spec reach(map(), target(), map()) :: map()
  def reach(note, %{scope: scope, memory_id: memory_id}, memory) do
    kept = NoteScope.keeps(scope)
    note = about(note, scope)

    ids =
      Map.new(NoteScope.ids(), fn id ->
        {id, if(id in kept, do: Map.get(note, id))}
      end)

    ids =
      case {scope, memory} do
        {scope, %{kind: :project, project_id: project_id}}
        when scope in [:project, :repository] ->
          %{ids | project_id: project_id}

        _other ->
          ids
      end

    owner_id = if scope == :personal, do: note.owner_id

    Map.merge(ids, %{memory_id: memory_id, scope: scope, owner_id: owner_id, state: :fresh})
  end

  # A lesson's step and workflow are the ones it is about, whatever the place it is in kept.
  defp about(%{kind: :lesson, about_workflow_id: id} = note, scope)
       when scope in [:step, :workflow] and is_binary(id),
       do: %{note | workflow_id: id, step_id: note.about_step_id, run_id: nil}

  defp about(note, _scope), do: note

  @doc "Where `note` is now, as a request keeps it (`from`), so Keep narrow and Undo find it again."
  @spec place(map()) :: map()
  def place(note) do
    Map.new(@place_keys, fn key -> {Atom.to_string(key), text(Map.get(note, key))} end)
  end

  defp text(nil), do: nil
  defp text(value) when is_atom(value), do: Atom.to_string(value)
  defp text(value), do: value

  @doc "A place `place/1` kept, as the note's attributes."
  @spec restore(map()) :: map()
  def restore(place) when is_map(place) do
    Map.new(@place_keys, fn key ->
      value = Map.get(place, Atom.to_string(key)) || Map.get(place, key)
      {key, atomized(key, value)}
    end)
  end

  defp atomized(key, value) when key in [:scope, :state] and is_binary(value),
    do: String.to_existing_atom(value)

  defp atomized(_key, value), do: value

  @doc """
  Where a new note that asks for the whole site waits while a person decides, as `{scope, ids}`:
  a run's note (`origin`, the run's `MishkaAutomation.Engine.Origin`) stays its workflow's, anyone
  else's theirs alone. Nil when it needs no one: it does not ask for the whole site of a shared
  memory, `writer` may share notes, or nobody writes it (the system's own writes).
  """
  @spec narrow(map(), map() | nil, map() | nil) :: {atom(), map()} | nil
  def narrow(_note, _origin, nil), do: nil

  def narrow(%{scope: :site, memory_kind: :shared}, origin, writer) do
    case {may_share?(writer), origin} do
      {true, _origin} -> nil
      {false, %{workflow_id: workflow_id}} when is_binary(workflow_id) -> {:workflow, %{}}
      {false, _none} -> {:personal, %{}}
    end
  end

  def narrow(_note, _origin, _writer), do: nil

  ## Words

  @doc "A place as the Ask form names it: This step, This run, The workflow, This repository, The project, The whole site."
  @spec ask_name(atom()) :: String.t()
  def ask_name(:step), do: gettext("This step")
  def ask_name(:run), do: gettext("This run")
  def ask_name(:workflow), do: gettext("The workflow")
  def ask_name(:repository), do: gettext("This repository")
  def ask_name(:project), do: gettext("The project")
  def ask_name(_site), do: gettext("The whole site")

  @doc "Who reads a place, the line under its card on the Ask form."
  @spec ask_line(atom()) :: String.t()
  def ask_line(:step), do: gettext("The step it was said of, in every run.")
  def ask_line(:run), do: gettext("Later steps of the same run.")
  def ask_line(:workflow), do: gettext("Every run of its workflow.")

  def ask_line(:repository),
    do: gettext("Every coding agent that works on it in this project, and no other step.")

  def ask_line(:project), do: gettext("Every workflow and bot of its project.")
  def ask_line(_site), do: gettext("Every workflow and bot of the site.")

  @doc """
  A place as the Approve form names it: Only its owner, One step, One run, One workflow, One
  repository, The project, The whole site. A held note of a notebook asks for its owner alone.
  """
  @spec approve_name(atom()) :: String.t()
  def approve_name(:personal), do: gettext("Only its owner")
  def approve_name(:step), do: gettext("One step")
  def approve_name(:run), do: gettext("One run")
  def approve_name(:workflow), do: gettext("One workflow")
  def approve_name(:repository), do: gettext("One repository")
  def approve_name(:project), do: gettext("The project")
  def approve_name(_site), do: gettext("The whole site")

  @doc "Who reads a place, the line under its card on the Approve form."
  @spec approve_line(atom()) :: String.t()
  def approve_line(:personal), do: gettext("Its owner alone, as before it waited.")
  def approve_line(:step), do: gettext("Only its own step of the run.")
  def approve_line(:run), do: gettext("Only the later steps of its run.")
  def approve_line(:workflow), do: gettext("Only the runs of its workflow.")

  def approve_line(:repository),
    do: gettext("Only the coding agents that work on it in this project.")

  def approve_line(:project), do: gettext("Every workflow and bot of its project.")
  def approve_line(_site), do: gettext("Every workflow and bot of the site.")

  @doc """
  Who reads a place, in a sentence: only its owner, its step, its run, its workflow, its repository, the project,
  everyone on this site.
  """
  @spec shared_with(atom()) :: String.t()
  def shared_with(:personal), do: gettext("only its owner")
  def shared_with(:step), do: gettext("its step")
  def shared_with(:run), do: gettext("its run")
  def shared_with(:workflow), do: gettext("its workflow")
  def shared_with(:repository), do: gettext("its repository")
  def shared_with(:project), do: gettext("the project")
  def shared_with(_site), do: gettext("everyone on this site")

  @doc """
  What an approval makes of a note, in a sentence: "shared with the project", and "kept for its owner
  alone" for a held note of a person's own, which nobody shares.
  """
  @spec shared(atom()) :: String.t()
  def shared(:personal), do: gettext("kept for its owner alone")

  def shared(scope),
    do: plain("default", gettext_noop("shared with {$place}"), place: shared_with(scope))

  @doc """
  Whether `note` is where a yes put it, or would put it: `place` is that scope and memory
  (`asked/1`). A note a person moved since is not.
  """
  @spec there?(map(), %{scope: atom(), memory_id: String.t() | nil}) :: boolean()
  def there?(note, %{scope: scope, memory_id: memory_id}),
    do: note.scope == scope and note.memory_id == memory_id

  @doc "The days \"Look at it again\" waits: never, 90 days (the default) or a year."
  @spec look_again_options() :: [{String.t(), String.t()}]
  def look_again_options,
    do: [
      {gettext("Never"), "never"},
      {gettext("In 90 days"), "90"},
      {gettext("In a year"), "365"}
    ]

  @doc "When a request approved now shows again: `again` is never, 90 or 365 days."
  @spec look_again_at(String.t() | nil, DateTime.t()) :: DateTime.t() | nil
  def look_again_at("never", _now), do: nil
  def look_again_at("365", now), do: DateTime.add(now, 365, :day)
  def look_again_at(_ninety, now), do: DateTime.add(now, 90, :day)

  ## Events

  @doc ~s(The installer event of a request kept open: `"knowledge:share:asked"`.)
  @spec asked_hook() :: String.t()
  def asked_hook, do: Events.knowledge_share_asked()

  @doc ~s(The installer event of a request decided: `"knowledge:share:decided"`.)
  @spec decided_hook() :: String.t()
  def decided_hook, do: Events.knowledge_share_decided()

  @doc "The telemetry event of a request kept open."
  @spec asked_event() :: [atom()]
  def asked_event, do: @asked_event

  @doc "The telemetry event of a request decided, taken back, undone or brought back."
  @spec decided_event() :: [atom()]
  def decided_event, do: @decided_event

  @doc "Tells that `request` is open: its telemetry, then its plugins (see the moduledoc)."
  @spec opened(map(), atom()) :: :ok
  def opened(request, answer \\ :open),
    do: told(@asked_event, Events.knowledge_share_asked(), request, answer)

  @doc "Tells that `request` was decided as `answer` (see the moduledoc)."
  @spec decided(map(), atom()) :: :ok
  def decided(request, answer),
    do: told(@decided_event, Events.knowledge_share_decided(), request, answer)

  defp told(event, hook, request, answer) do
    from =
      case request.from || %{} do
        %{"state" => "needs_approval"} -> "held"
        place -> place["scope"]
      end

    :telemetry.execute(event, %{count: 1}, %{
      site_id: request.site_id,
      from: from,
      to: request.to_scope,
      answer: answer
    })

    Hook.call(hook, %{
      request: request,
      note_id: request.note_id,
      site_id: request.site_id,
      from: from,
      to: request.to_scope,
      answer: answer
    })

    :ok
  end
end
