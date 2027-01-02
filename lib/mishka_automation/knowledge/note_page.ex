# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.NotePage do
  @moduledoc """
  What the page of one note reads (#234), each block in one read as the person on the page, so
  it shows only what the notes' own policies let them see:

    * `note/2`: the note, an archived one too, with its memory, project, workflow, the note it
      replaced, its current version's text when it has no summary, who added it (and the workflow of the run that kept it), whether it asks to be
      shared (`open_share_id`), its runs this month and its finds of the last 14 days;
    * `open_share/2`: its open share request, when it has one (#235);
    * `numbers/2`: its item's pieces, how many are embedded, and its usual place in the results
      (one aggregate of the reads), for the four numbers over the tabs;
    * `pieces/2`: whether the Text tab's gervaz table reads its pieces (the built-in system), or
      the pieces a plugin's store reads back;
    * `versions/2`: its versions, newest first, and the notes that replaced it (the Versions tab);
    * `reads/2`: the latest reads of it, with the runs and their workflows (Used by runs);
    * `who/2`: "Who can find it" (Sharing), each row answered by the filter search itself uses
      (`MishkaAutomation.Knowledge.Search.base/2`) and the note's own read rule
      (`MishkaAutomation.Resources.Checks.KnowledgeReach`) over the note's pieces, never a second
      copy of either;
    * `sharing/2`: `who/2` and the note's share requests, newest first (Sharing's history).

  A master reads the site picked in the head; with All sites picked there is no note to read.
  """

  require Ash.Query

  alias MishkaAutomation.Knowledge.{Capture, Reader, Search, Spaces}
  alias MishkaAutomation.Knowledge.System, as: MemorySystem
  alias MishkaAutomation.Knowledge.System.Filter
  alias MishkaAutomation.{KnowledgeCapture, KnowledgeItem, KnowledgeMemory, KnowledgeNote}
  alias MishkaAutomation.{KnowledgeNoteVersion, KnowledgePiece, KnowledgeRead, People}
  alias MishkaAutomation.Resources.Calculations.PersonText
  alias MishkaAutomation.Resources.Checks.KnowledgeReach
  alias MishkaAutomation.Spend.Page, as: SpendPage

  @reads_shown 20

  @doc """
  The note `id` as `actor` reads it on their site: `{:ok, note}`, or `{:error, :not_here}` for a wrong id
  or one of another site. A master's page works in the note's own site (`MishkaAutomationWeb.RecordSite`),
  so one with no site has no note here.
  """
  @spec note(map(), String.t()) :: {:ok, KnowledgeNote.t()} | {:error, :not_here}
  def note(%{site_id: nil}, _id), do: {:error, :not_here}

  def note(actor, id) do
    with {:ok, _uuid} <- Ecto.UUID.cast(id),
         {:ok, %KnowledgeNote{} = note} <-
           KnowledgeNote
           |> Ash.Query.for_read(:with_archived, %{id: id}, actor: actor, tenant: actor.site_id)
           |> Ash.Query.load([
             :added_by_text,
             :runs_read,
             :runs_read_month,
             :finds,
             :open_share_id,
             added_in_run: [workflow: [:name]],
             memory: [:name, :kind],
             project: [:name],
             workflow: [:name],
             replaces: [:title, :state]
           ])
           |> Ash.read_one() do
      {:ok, with_text(note, actor)}
    else
      _none -> {:error, :not_here}
    end
  end

  # The Text tab shows the note's text, under its summary when it has one: its current version,
  # read as the person.
  defp with_text(note, actor) do
    case Ash.load(note, [current_version: [:text, :left_out, :dated_on, :inserted_at]],
           actor: actor,
           tenant: note.site_id
         ) do
      {:ok, loaded} -> loaded
      {:error, _not_allowed} -> note
    end
  end

  @doc """
  The open share request of `note` with who asked and who decides, or nil: one read when it has
  one. Read whoever looks: the page shows it to every reader of the note, as its pill does; the
  names are as `actor` may see them.
  """
  @spec open_share(KnowledgeNote.t(), map()) :: MishkaAutomation.KnowledgeShareRequest.t() | nil
  def open_share(%{open_share_id: id, site_id: site_id}, actor) when is_binary(id) do
    MishkaAutomation.KnowledgeShareRequest
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.load([:asked_by_text, :decider_text, :note_project_name, :to_memory_name])
    |> Ash.read_one!(actor: actor, tenant: site_id, authorize?: false)
  end

  def open_share(_note, _actor), do: nil

  @doc """
  Sharing's blocks: "Who can find it" (`who/2`) and the note's share requests, newest first,
  at most 20, with who asked, who decides, who answered and what became of them before (`past`,
  each line with its person as `by`). The requests are read whoever looks:
  the history of who may read a note is the note's own. The names are as `actor` may see them,
  their own by name (a master's too).

  `history` is the note's own, each line with its person as `by` and, for a move, the memories as
  `from_name` and `to_name`: only those `actor` may read, one read when it was ever moved.
  """
  @spec sharing(KnowledgeNote.t(), map()) ::
          {:ok, %{who: list(), requests: list(), history: [map()]}}
  def sharing(note, actor) do
    {:ok, who} = who(note, actor)

    requests =
      MishkaAutomation.KnowledgeShareRequest
      |> Ash.Query.for_read(:of_note, %{note_id: note.id}, actor: actor)
      |> Ash.Query.load([
        :asked_by_text,
        :decider_text,
        :decided_by_text,
        :asked_since,
        :note_project_name,
        :to_memory_name
      ])
      |> Ash.read!(actor: actor, tenant: note.site_id, authorize?: false)

    people =
      requests
      |> Enum.flat_map(& &1.past)
      |> Enum.concat(note.history)
      |> Enum.map(& &1["by_id"])
      |> People.by_id(actor)

    memories = memory_names(note, actor)

    history =
      for line <- by(note.history, people),
          do:
            Map.merge(line, %{
              "from_name" => memories[line["from"]],
              "to_name" => memories[line["to"]]
            })

    requests = Enum.map(requests, &%{&1 | past: by(&1.past, people)})
    {:ok, %{who: who, requests: requests, history: history}}
  end

  # Who each line is of, as `by`.
  defp by(lines, people),
    do: Enum.map(lines, &Map.put(&1, "by", people[&1["by_id"]][:name]))

  defp memory_names(note, actor) do
    case for line <- note.history, id <- [line["from"], line["to"]], id, uniq: true, do: id do
      [] ->
        %{}

      ids ->
        KnowledgeMemory
        |> Ash.Query.filter(id in ^ids)
        |> Ash.Query.select([:id, :name])
        |> Ash.read!(actor: actor, tenant: note.site_id)
        |> Map.new(&{&1.id, &1.name})
    end
  end

  @doc """
  The note's pieces, how many of them have a vector in the site's live space (`embedded`, nil
  while the site embeds nothing) and its usual place among a search's hits (the average of the
  places its reads had, `nil` before a run read it): one read of its item, one aggregate of its
  reads, one read of the capture it came from (`written`, `Capture.written/1`) and, with a live
  space, one count of its embedded pieces.
  """
  @spec numbers(KnowledgeNote.t(), map()) ::
          {:ok,
           %{
             pieces: non_neg_integer(),
             embedded: non_neg_integer() | nil,
             place: pos_integer() | nil,
             item: atom() | nil,
             written: map() | nil
           }}
  def numbers(note, actor) do
    item =
      KnowledgeItem
      |> Ash.Query.filter(note_id == ^note.id)
      |> Ash.Query.select([:id, :state, :pieces_count])
      |> Ash.read_one!(actor: actor, tenant: note.site_id)

    place =
      KnowledgeRead
      |> Ash.Query.filter(note_id == ^note.id and outcome == :read and not is_nil(rank))
      |> Ash.aggregate!({:avg, :avg, field: :rank}, actor: actor, tenant: note.site_id)
      |> Map.fetch!(:avg)

    {:ok,
     %{
       pieces: (item && item.pieces_count) || 0,
       embedded: note.site_id |> Spaces.live() |> embedded(note, actor),
       item: item && item.state,
       place: whole(place),
       written: written(note, actor)
     }}
  end

  # The steps of the capture the note came from say who wrote its summary and tags; every reader of
  # the note may know it, and what it cost only who reads usage.
  defp written(note, actor) do
    steps =
      KnowledgeCapture
      |> Ash.Query.filter(note_id == ^note.id)
      |> Ash.Query.select([:id, :steps])
      |> Ash.Query.sort(inserted_at: :asc)
      |> Ash.Query.limit(1)
      |> Ash.read!(tenant: note.site_id, authorize?: false)
      |> Enum.flat_map(& &1.steps)

    case {Capture.written(steps), SpendPage.reads?(actor)} do
      {%{by: :model} = written, false} -> Map.drop(written, [:cost, :unpriced])
      {written, _reads?} -> written
    end
  end

  defp embedded(nil, _note, _actor), do: nil

  defp embedded(%{id: space_id}, note, actor) do
    KnowledgePiece
    |> Ash.Query.filter(exists(vectors, space_id == ^space_id))
    |> MemorySystem.Postgres.of_note(note.id)
    |> Ash.count!(actor: actor, tenant: note.site_id)
  end

  defp whole(nil), do: nil
  defp whole(%Decimal{} = place), do: place |> Decimal.round() |> Decimal.to_integer()
  defp whole(place) when is_number(place), do: round(place)

  @doc """
  The note's pieces for the Text tab: `:table` for a note of the built-in system, whose pieces the
  page's gervaz table reads a page at a time (`MishkaAutomation.KnowledgePiece`'s
  `:knowledge_note_pieces`), or the pieces of a store a plugin added, in their order, as the store
  reads them back (their place, first words and size).
  """
  @spec pieces(KnowledgeNote.t(), map()) :: {:ok, :table | [map()]} | {:error, term()}
  def pieces(note, _actor) do
    case MemorySystem.of_memory(note.site_id, note.memory_id) do
      MemorySystem.Postgres -> {:ok, :table}
      store -> store_pieces(store, note)
    end
  end

  # A note kept in a store a plugin added: its item's pieces as the store reads them back, when
  # the note's item is fresh (who reads the note was asked when it was opened).
  defp store_pieces(store, note) do
    with {:ok, %KnowledgeItem{id: id}} <-
           KnowledgeItem
           |> Ash.Query.filter(note_id == ^note.id and state == :fresh)
           |> Ash.Query.select([:id])
           |> Ash.read_one(tenant: note.site_id, authorize?: false),
         {:ok, pieces} <- store.read([id], %{site_id: note.site_id}) do
      {:ok,
       pieces
       |> Enum.take(50)
       |> Enum.map(&%{id: &1[:id], place: &1.place, text: &1.text, tokens: &1[:tokens] || 0})}
    else
      {:ok, nil} -> {:ok, []}
      {:error, error} -> {:error, error}
    end
  end

  @doc """
  The text of `note`'s current version as `actor` may read it, for "Edit the note": one read, nil
  when it has none.
  """
  @spec text(KnowledgeNote.t(), map()) :: String.t() | nil
  def text(note, actor) do
    KnowledgeNoteVersion
    |> Ash.Query.for_read(:of_note, %{note_id: note.id}, actor: actor, tenant: note.site_id)
    |> Ash.Query.filter(number == ^note.version_number)
    |> Ash.Query.select([:text])
    |> Ash.read_one()
    |> case do
      {:ok, %{text: text}} -> text
      _none -> nil
    end
  end

  @doc """
  The note's versions, newest first, each with who wrote it and, after the first, whether its
  text is the one before it (`text_unchanged` in its metadata: only the title, the summary or
  the tags changed), and the notes that replaced it (a newer pricing table), each a link on the
  Versions tab.
  """
  @spec versions(KnowledgeNote.t(), map()) ::
          {:ok, %{versions: [KnowledgeNoteVersion.t()], replaced_by: [KnowledgeNote.t()]}}
  def versions(note, actor) do
    versions =
      KnowledgeNoteVersion
      |> Ash.Query.for_read(:of_note, %{note_id: note.id}, actor: actor, tenant: note.site_id)
      |> Ash.Query.calculate(:by_text, :string, {PersonText, relationship: :by})
      |> Ash.Query.load(:old)
      |> Ash.read!()
      |> text_unchanged()

    replaced_by =
      KnowledgeNote
      |> Ash.Query.filter(replaces_id == ^note.id)
      |> Ash.Query.select([:id, :title, :state, :inserted_at])
      |> Ash.read!(actor: actor, tenant: note.site_id)

    {:ok, %{versions: versions, replaced_by: replaced_by}}
  end

  @doc """
  Marks each version (newest first) whose text is the one of the version before it,
  `text_unchanged: true` in its metadata; the first version is never unchanged.
  """
  @spec text_unchanged([KnowledgeNoteVersion.t()]) :: [KnowledgeNoteVersion.t()]
  def text_unchanged(versions) do
    Enum.zip_with(versions, Enum.drop(versions, 1) ++ [nil], fn version, before ->
      Ash.Resource.put_metadata(version, :text_unchanged, unchanged?(version, before))
    end)
  end

  defp unchanged?(%{number: number, text: text}, %{number: before, text: text})
       when before == number - 1,
       do: true

  defp unchanged?(_version, _before), do: false

  @doc """
  The latest reads of the note, newest first, with each run's workflow, and how many it had in
  the last 30 days: one read with its count.
  """
  @spec reads(KnowledgeNote.t(), map()) ::
          {:ok, %{reads: [KnowledgeRead.t()], month: non_neg_integer()}}
  def reads(note, actor) do
    month = DateTime.add(DateTime.utc_now(), -30, :day)

    page =
      KnowledgeRead
      |> Ash.Query.filter(note_id == ^note.id and inserted_at >= ^month)
      |> Ash.Query.sort(inserted_at: :desc, id: :desc)
      |> Ash.Query.load(run: [workflow: [:name]])
      |> Ash.read!(
        actor: actor,
        tenant: note.site_id,
        page: [limit: @reads_shown, count: true]
      )

    {:ok, %{reads: page.results, month: page.count || length(page.results)}}
  end

  @doc """
  "Who can find it": for each kind of reader, whether a search of theirs can return the note,
  as `[{key, :yes | :no | :never}]`. Each row asks the database whether one of the note's pieces
  passes that reader's filter, so a note with no pieces (old, archived, or not cut yet) is found
  by nobody:

    * `:own`, a run of the note's own step, run, workflow or project (or the person themselves,
      for their own note);
    * `:project`, another workflow of its project;
    * `:other_project`, a run of another project;
    * `:outsider`, a person of the site who is in none of its projects;
    * `:other_site`, never: a search reads only its own site.
  """
  @spec who(KnowledgeNote.t(), map()) :: {:ok, [{atom(), :yes | :no | :never}]}
  def who(note, actor), do: note |> kept_in() |> who(note, actor)

  defp who(kept, %KnowledgeNote{scope: :personal} = note, actor) do
    {:ok,
     [
       own: found?(kept, note, page_reader(note, actor)),
       project: :no,
       other_project: :no,
       outsider: :no,
       other_site: :never
     ]}
  end

  defp who(kept, note, actor) do
    {:ok,
     [
       own: found?(kept, note, run_reader(note, actor, own_ids(note))),
       project:
         found?(kept, note, run_reader(note, actor, %{project_id: note.project_id || stranger()})),
       other_project: found?(kept, note, run_reader(note, actor, %{project_id: stranger()})),
       outsider: outsider(kept, note),
       other_site: :never
     ]}
  end

  defp own_ids(note),
    do: %{
      project_id: note.project_id || stranger(),
      workflow_id: note.workflow_id,
      run_id: note.run_id,
      step_id: note.step_id
    }

  defp page_reader(note, actor),
    do: %Reader{actor: actor, site_id: note.site_id, memory_ids: [note.memory_id], caller: :page}

  defp run_reader(note, actor, ids),
    do: struct(page_reader(note, actor), Map.put(ids, :caller, :step))

  # Where the note's pieces are: the built-in rows, asked in SQL; or a store a plugin added
  # (`MishkaAutomation.Knowledge.System`), whose fresh item's copies are asked the same rule as
  # data (`MishkaAutomation.Knowledge.System.Filter`), one read of the item.
  defp kept_in(note) do
    case MemorySystem.of_memory(note.site_id, note.memory_id) do
      MemorySystem.Postgres ->
        :built_in

      _store ->
        KnowledgeItem
        |> Ash.Query.filter(note_id == ^note.id and state == :fresh)
        |> Ash.read_one(tenant: note.site_id, authorize?: false)
        |> case do
          {:ok, %KnowledgeItem{} = item} -> {:store, item}
          _none -> {:store, nil}
        end
    end
  end

  defp found?({:store, nil}, _note, _reader), do: :no

  defp found?({:store, item}, note, reader) do
    reader
    |> Filter.new([note.memory_id])
    |> Filter.match?(item)
    |> then(&if(&1, do: :yes, else: :no))
  end

  defp found?(:built_in, note, reader) do
    reader
    |> Search.base(%{memory_ids: reader.memory_ids, widest: :site})
    |> MemorySystem.Postgres.of_note(note.id)
    |> Ash.exists?()
    |> then(&if(&1, do: :yes, else: :no))
  end

  # A person of the site with no project and no notebook: the note's own read rule, filled for
  # an account that holds nothing, over its pieces.
  defp outsider({:store, _item} = kept, note) do
    nobody = %{id: stranger(), site_id: note.site_id, permissions: []}

    found?(kept, note, %Reader{actor: nobody, site_id: note.site_id, memory_ids: [note.memory_id]})
  end

  defp outsider(:built_in, note) do
    nobody = %{id: stranger(), site_id: note.site_id, permissions: []}

    rule =
      nobody
      |> KnowledgeReach.filter(nil, of: :piece)
      |> Ash.Expr.fill_template(actor: nobody)

    KnowledgePiece
    |> MemorySystem.Postgres.of_note(note.id)
    |> Ash.Query.filter(^rule)
    |> Ash.exists?(tenant: note.site_id, authorize?: false)
    |> then(&if(&1, do: :yes, else: :no))
  end

  defp stranger, do: Ash.UUID.generate()
end
