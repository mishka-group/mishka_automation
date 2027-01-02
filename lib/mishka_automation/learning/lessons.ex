# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.Lessons do
  @moduledoc """
  The lessons of a site as Checks and learning shows them (#338), or of every site for a master on All
  sites: what waits for a person, what runs read now and what they read no more. A lesson is a note of
  Knowledge of the kind `lesson`, read as the person on the page, so another project's, or another site's
  for the people of one, is never here.

  | Tab | Which |
  |---|---|
  | `:proposed` | waits, with an open request to reach further |
  | `:active` | runs in its reach read it |
  | `:retired` | a person marked it old, or its end date passed |

  A dismissed one is on no tab: its request was answered "Keep narrow", and what it said may be
  proposed again (`MishkaAutomation.Learning.Proposals`).

  What a person does here is what they do on Knowledge and in Decisions: approving and dismissing
  answer the lesson's share request (`MishkaAutomation.Knowledge.ShareForms.answer/3`), retiring and
  bringing back are the note's own steps, so each place tells the same story. Each is done by who the person is on
  the lesson's own site (`MishkaAutomation.Scope.at/2`), its `site_id`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.Knowledge.{Share, ShareForms}
  alias MishkaAutomation.{KnowledgeNote, KnowledgeNoteVersion}
  alias MishkaAutomation.{KnowledgeShareRequest, People}
  alias MishkaAutomation.Learning.{Effect, LessonPick, LessonPlaces, LessonReach, Trial}
  alias MishkaAutomation.{Project, Scope, Wait, Workflow}
  alias MishkaAutomation.Resources.Changes.KnowledgeShareUndo
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @tabs [:proposed, :active, :retired]
  @most 50
  @name 60
  @judged 20
  @readers for area <- ~w(admin:dashboard admin:api),
               step <- ["", ":write", ":memory", ":share"],
               do: "#{area}:automation:knowledge#{step}"

  @typedoc "Where a lesson stands for a person."
  @type tab :: :proposed | :active | :retired

  @doc "The tabs, in the page's order."
  @spec tabs() :: [tab()]
  def tabs, do: @tabs

  @doc "The tabs of `actor`: what waits for a decision is shown to who may take it."
  @spec tabs(map() | nil) :: [tab()]
  def tabs(actor), do: if(may_decide?(actor), do: @tabs, else: @tabs -- [:proposed])

  @doc "The permissions that read Knowledge, which lessons are notes of."
  @spec readers() :: [String.t()]
  def readers, do: @readers

  @doc "Whether `actor` may read lessons, `context` that of the call, which says where it comes from."
  @spec may_read?(map() | nil, map()) :: boolean()
  def may_read?(actor, context \\ %{}),
    do: is_map(actor) and AccessPermissions.match?(actor, context, permissions: @readers)

  @doc "Whether `actor` may approve or dismiss a lesson."
  @spec may_decide?(map() | nil) :: boolean()
  defdelegate may_decide?(actor), to: Share, as: :may_share?

  @doc "The lessons whoever works at `place` reads, and the ones the limit left out: `MishkaAutomation.Learning.LessonReach.in_reach/2`."
  @spec in_reach(LessonReach.place(), keyword()) :: LessonReach.found()
  defdelegate in_reach(place, opts \\ []), to: LessonReach

  @doc "The places a lesson may be given, the narrowest first, each with what it holds: `MishkaAutomation.Learning.LessonPlaces.places/2`."
  @spec places(String.t() | map(), map()) :: [LessonPlaces.place()]
  defdelegate places(lesson, actor), to: LessonPlaces

  @doc "The lessons `actor` may read, of their site, or of every site for a master on All sites, as a query."
  @spec read(map()) :: Ash.Query.t()
  def read(%{site_id: site_id} = actor) do
    KnowledgeNote
    |> Scope.reading(actor, site_id)
    |> everywhere(site_id)
    |> Ash.Query.filter(kind == :lesson)
  end

  # What a lesson loads, such as the runs that read it, is then read on the lesson's own site.
  defp everywhere(query, nil), do: Reads.every_site(query)
  defp everywhere(query, _site_id), do: query

  @doc "How many lessons each of their tabs holds for `actor`, of those `kept` leaves. One read."
  @spec counts(map(), LessonPick.kept()) :: %{tab() => non_neg_integer()}
  def counts(%{site_id: site_id} = actor, kept \\ %{}) do
    counts = for tab <- tabs(actor), do: {tab, :count, query: on(KnowledgeNote, tab)}

    actor
    |> read()
    |> LessonPick.keep(kept, actor)
    |> Ash.aggregate!(counts, Scope.opts(actor, site_id))
  end

  @doc """
  The lessons of `tab` for `actor`, of their site or of every site for a master on All sites, the newest first, `limit` from `offset`, those that
  `kept` leaves (`t:MishkaAutomation.Learning.LessonPick.kept/0`), or those of `ids` alone. Each as the page draws it: its text, where it came from, and by its tab the request
  with the places a person may pick and what its trial found (`MishkaAutomation.Learning.Trial`),
  where it reaches with what it changed, or why it was retired.
  """
  @spec rows(map(), tab(), keyword()) :: [map()]
  def rows(actor, tab, opts \\ []) do
    actor
    |> read()
    |> on(tab)
    |> named(opts[:ids])
    |> LessonPick.keep(opts[:kept] || %{}, actor)
    |> Ash.Query.sort(sorted(tab))
    |> Ash.Query.offset(opts[:offset] || 0)
    |> Ash.Query.limit(opts[:limit] || @most)
    |> Ash.Query.load(loads(tab))
    |> Ash.read!()
    |> older(actor)
    |> shaped(tab, actor)
  end

  @doc "Those of `query`, the lessons, that are on `tab`."
  @spec on(Ash.Query.t() | module(), tab()) :: Ash.Query.t()
  def on(query, :proposed),
    do:
      Ash.Query.filter(query, state == :needs_approval and exists(share_requests, state == :open))

  def on(query, :active), do: Ash.Query.filter(query, state == :fresh)
  def on(query, :retired), do: Ash.Query.filter(query, state == :old)

  defp named(query, nil), do: query
  defp named(query, ids), do: Ash.Query.filter(query, id in ^ids)

  defp sorted(:proposed), do: [inserted_at: :desc, id: :desc]
  defp sorted(:active), do: [active_since: :desc_nils_last, id: :desc]
  defp sorted(:retired), do: [old_at: :desc_nils_last, id: :desc]

  defp loads(tab) do
    [
      project: Ash.Query.select(Project, [:id, :name]),
      about_workflow: workflow(),
      current_version: [:text]
    ] ++ loads_of(tab)
  end

  defp workflow, do: Ash.Query.select(Workflow, [:id, :name, :draft])

  # A lesson kept before `about_workflow_id` was has its workflow as its own place, or by the run whose
  # draft was judged. Read only when a page holds one.
  defp older(notes, actor) do
    case Enum.filter(notes, &is_nil(&1.about_workflow_id)) do
      [] ->
        notes

      older ->
        ids = Enum.map(older, & &1.id)

        found =
          actor
          |> read()
          |> Ash.Query.filter(id in ^ids)
          |> Ash.Query.load(workflow: workflow(), added_in_run: [workflow: workflow()])
          |> Ash.read!()
          |> Map.new(&{&1.id, &1.workflow || (&1.added_in_run && &1.added_in_run.workflow)})

        Enum.map(notes, &%{&1 | about_workflow: found[&1.id] || &1.about_workflow})
    end
  end

  defp loads_of(:proposed),
    do: [:memory, share_requests: Ash.Query.filter(KnowledgeShareRequest, state == :open)]

  defp loads_of(:active) do
    approved =
      KnowledgeShareRequest
      |> Ash.Query.filter(state == :approved)
      |> Ash.Query.load(:asked_since)
      |> Ash.Query.sort(decided_at: :desc)

    [:runs_read, share_requests: approved]
  end

  defp loads_of(:retired), do: []

  ## A row

  defp shaped([], _tab, _actor), do: []

  defp shaped(notes, :proposed, actor) do
    sites = site_memories(notes)
    tried = notes |> Enum.map(& &1.id) |> Trial.of(actor.site_id)

    for %{share_requests: [request | _none]} = note <- notes do
      places =
        request
        |> Share.options(note, note.memory, sites[note.site_id])
        |> Enum.map(&place(&1, note))

      Map.merge(row(note), %{
        request_id: request.id,
        places: places,
        asked: Share.value(Share.asked(request)),
        tried: tried[note.id]
      })
    end
  end

  defp shaped(notes, :active, actor) do
    effects = Effect.of(notes, actor.site_id)
    names = names(notes, &approver/1, actor)

    for note <- notes do
      Map.merge(row(note), %{
        place: reaches(note),
        by: names[approver(note)],
        since: note.active_since || note.inserted_at,
        read_by: note.runs_read,
        undo: own_answer(note, actor),
        effect: effects[note.id]
      })
    end
  end

  defp shaped(notes, :retired, actor) do
    names = names(notes, &retirer/1, actor)

    for note <- notes do
      Map.merge(row(note), %{
        place: reaches(note),
        by: names[retirer(note)],
        at: note.old_at || note.ends_at,
        why: note.old_reason
      })
    end
  end

  # The request whose approval `actor` may still take back.
  defp own_answer(%{share_requests: [request | _older]}, actor),
    do: if(KnowledgeShareUndo.undoable?(request, actor), do: request.id)

  defp own_answer(_note, _actor), do: nil

  defp row(note) do
    workflow = note.about_workflow

    %{
      id: note.id,
      site_id: note.site_id,
      text: note.current_version && note.current_version.text,
      source: note.source,
      workflow: workflow && workflow.name,
      workflow_id: workflow && workflow.id,
      writer: writer(note),
      kept_at: note.inserted_at
    }
  end

  # The model its words are of, while nobody wrote them again.
  defp writer(%{writer_model: model, version_number: number}) when number in [nil, 1], do: model
  defp writer(_written_again), do: nil

  # The own memory of each site, one read for a page of them, and only when a lesson waits in another.
  defp site_memories(notes) do
    sites = for %{memory: %{kind: kind}, site_id: id} when kind != :shared <- notes, do: id
    sites |> Enum.uniq() |> LessonPlaces.site_memories()
  end

  defp place(target, note),
    do: %{
      value: Share.value(target),
      name: LessonPlaces.name(target.scope, note),
      line: Share.ask_line(target.scope)
    }

  defp reaches(note), do: LessonPlaces.name(note.scope, note)

  defp approver(%{share_requests: [%{decided_by_id: id} | _older]}), do: id
  defp approver(_note), do: nil

  defp retirer(%{history: history}) do
    history
    |> List.wrap()
    |> Enum.reverse()
    |> Enum.find_value(&(&1["what"] == "old" && &1["by_id"]))
  end

  defp names(notes, who, actor) do
    notes
    |> Enum.map(who)
    |> People.by_id(actor)
    |> Map.new(fn {id, person} -> {id, person.name} end)
  end

  @doc """
  The answers the lesson `id` was made of, the newest first and twenty at most, those of the cards
  `actor` may read: `%{card_id:, note:, kind:, at:}` each. Two reads.
  """
  @spec judged(String.t(), map()) :: [map()]
  def judged(id, %{site_id: site_id} = actor) do
    opts = [actor: actor, tenant: site_id]

    case Ash.get(KnowledgeNote, id, opts) do
      {:ok, %{kind: :lesson} = note} -> note |> cards() |> answers(opts)
      _none -> []
    end
  end

  defp cards(%{from_card_ids: [_one | _more] = ids}), do: ids
  defp cards(%{from_card_id: id}), do: List.wrap(id)

  defp answers([], _opts), do: []

  defp answers(ids, opts) do
    Wait
    |> Ash.Query.for_read(:read, %{}, opts)
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.select([:id, :answer, :answer_kind, :answered_at])
    |> Ash.Query.sort(answered_at: :desc)
    |> Ash.Query.limit(@judged)
    |> Ash.read!()
    |> Enum.map(
      &%{card_id: &1.id, note: &1.answer["note"], kind: &1.answer_kind, at: &1.answered_at}
    )
  end

  ## What a person does

  @doc """
  Approves the lesson of the request `id` for the place `to` (one of its row's `places`): the next run
  in its reach reads it. No day is set to look at it again, since what it changed stands on the page.
  """
  @spec approve(String.t(), String.t() | nil, map()) :: {:ok, map()} | {:error, term()}
  def approve(id, to, actor),
    do: answer(id, %{"answer" => "approved", "to" => to, "again" => "never"}, actor)

  @doc "Dismisses the lesson of the request `id`: no run reads it, and `why` stays with its request."
  @spec dismiss(String.t(), String.t() | nil, map()) :: {:ok, map()} | {:error, term()}
  def dismiss(id, why, actor),
    do: answer(id, %{"answer" => "rejected", "note" => why || ""}, actor)

  @doc "Takes an answer back (Undo): the request `id` is open again and its lesson waits."
  @spec undo(String.t(), map()) :: {:ok, map()} | {:error, term()}
  def undo(id, actor) do
    with {:ok, request} <- request(id, actor), do: Scope.update(request, :undo, %{}, actor)
  end

  @doc "Retires the active lesson `id`: the next run stops reading it. `why` is kept with it."
  @spec retire(String.t(), String.t() | nil, map()) :: {:ok, map()} | {:error, term()}
  def retire(id, why, actor), do: step(id, :fresh, {:make_old, %{why: why}}, actor)

  @doc "Brings the retired lesson `id` back: the next run reads it, and what it changes is counted anew."
  @spec bring_back(String.t(), map()) :: {:ok, map()} | {:error, term()}
  def bring_back(id, actor), do: step(id, :old, {:make_fresh, %{}}, actor)

  @doc "The words of the lesson a step or an answer was about (`t:Ash.Resource.record/0` of either), cut for a message."
  @spec name(map()) :: String.t()
  def name(%KnowledgeShareRequest{note_id: id, site_id: site_id}),
    do: name(%{id: id, site_id: site_id})

  def name(%{id: id, site_id: site_id}) do
    KnowledgeNoteVersion
    |> Ash.Query.filter(note_id == ^id)
    |> Ash.Query.select([:id, :text])
    |> Ash.Query.sort(number: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
    |> then(&cut(&1.text))
  end

  defp cut(text) do
    case String.slice(text, 0, @name) do
      ^text -> text
      cut -> String.trim_trailing(cut) <> "…"
    end
  end

  # An Undo pressed late may name a lesson that is waiting again or was retired by someone else.
  defp step(id, from, {action, input}, actor) do
    case Ash.get(KnowledgeNote, id, actor: actor, tenant: actor.site_id) do
      {:ok, %{kind: :lesson, state: ^from} = note} -> Scope.update(note, action, input, actor)
      {:ok, _moved} -> {:error, moved()}
      {:error, error} -> {:error, error}
    end
  end

  defp moved,
    do:
      InvalidAttribute.exception(
        field: :state,
        message: gettext("Nothing was changed: this lesson is on another tab now.")
      )

  defp answer(id, answer, actor) do
    with {:ok, request} <- request(id, actor), do: ShareForms.answer(request, answer, actor)
  end

  defp request(id, actor),
    do: Ash.get(KnowledgeShareRequest, id, actor: actor, tenant: actor.site_id)
end
