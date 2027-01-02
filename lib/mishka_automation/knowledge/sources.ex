# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Sources do
  @moduledoc """
  Sources that capture by themselves (#238, `docs/knowledge.md` "Sources"): what one run of a
  `MishkaAutomation.KnowledgeSource` does. A run is many captures, not a pipeline of its own:
  each new thing it finds goes through the one door's six steps
  (`MishkaAutomation.KnowledgeCapture :from_source`, `MishkaAutomation.Knowledge.Capture`), as
  the person who added the source, straight to the source's memory: a project's memory takes
  the note at once; a shared one takes it once a person approves its share request, as a note a
  person keeps for the whole site waits (#235).

  One run, `run/2`, as the source's person (a master as the admin of the source's site):

    1. **Back-pressure.** While 20 of the source's captures still wait for their job, the run
       snoozes for 10 minutes and reads nothing (`[:source, :snoozed]`).
    2. **The cap.** What it kept today (in the site's time zone) counts against `cap`; with none
       left it reads nothing and comes back at the start of the next day.
    3. **Read.** The source's `entries/2` (`MishkaAutomation.Knowledge.Source.Crawl`, `Feed`,
       `Folder`, or a plugin's) answers what it finds, each with its key and its text's hash.
    4. **Keep what is new.** A key it has not kept, or one waiting from an earlier day, is
       captured; a key kept before whose hash changed is kept again as a new version of its
       note (`KnowledgeNote :edit`, "The page changed."); a key with the same hash, or a text the
       source already kept under another key, is not kept again. Past the cap the rest waits
       (`KnowledgeSourceEntry` `:waiting`) and the source comes back at the start of the next
       day (`[:source, :capped]`).
       A page that is not worth keeping (`MishkaAutomation.Knowledge.Worth`) is no entry: `last_run`
       counts it under its reason in `left_out`.
    5. **Gone.** A run that read all of its site (`complete`) marks what it no longer found
       `:gone`; the notes stay, since a captured note is the truth.

  **Nobody answers.** When the address cannot be reached now (`{:away, sentence}`,
  `MishkaAutomation.Knowledge.Source.Away`) the run comes back after 10 minutes, then 30, then 60,
  and after that at the source's next time; `last_run` counts them as `tries`.

  Its answer is written on the row (`last_run`, `last_run_at`, `next_run_at`), which the page
  follows by the row's broadcast.

  ## Telemetry

    * the span `[:mishka_cms, :automation_knowledge, :capture]` around one run, as around one
      capture (`MishkaAutomation.Knowledge.Capture`): `:start` with `site_id`, `source` (the kind)
      and `source_id`; `:stop` adds `kept`, `waiting` and `outcome` (`:ran`, `:capped`,
      `:snoozed`, `:failed`);
    * `[:mishka_cms, :automation_knowledge, :source, :capped]`, `%{count: waiting}`, when a run
      reached its day's cap, with `site_id`, `source`, `source_id`;
    * `[:mishka_cms, :automation_knowledge, :source, :snoozed]`, `%{count: waiting_captures}`.

  No event carries an address, a text or the person's name.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query
  require Logger

  alias MishkaAutomation.Hub.Error.Raised

  alias MishkaAutomation.Engine.Actor
  alias MishkaAutomation.Knowledge.{Capture, LeftOut, Source}
  alias MishkaAutomation.{KnowledgeCapture, KnowledgeMemory, KnowledgeNote}
  alias MishkaAutomation.{KnowledgeSource, KnowledgeSourceEntry, SiteClock}
  alias MishkaAutomation.Triggers.Clock
  alias MishkaCmsCore.Accounts.AdminSite

  @span [:mishka_cms, :automation_knowledge, :capture]
  @capped [:mishka_cms, :automation_knowledge, :source, :capped]
  @snoozed [:mishka_cms, :automation_knowledge, :source, :snoozed]
  @busy 20
  @snooze_minutes 10
  @again_minutes [10, 30, 60]
  @crons %{hour: "0 * * * *", night: "0 3 * * *", week: "0 3 * * 1"}

  @doc "The moment a run reached its day's cap (see the moduledoc)."
  @spec capped_event() :: [atom()]
  def capped_event, do: @capped

  @doc "The moment a run snoozed behind its own captures (see the moduledoc)."
  @spec snoozed_event() :: [atom()]
  def snoozed_event, do: @snoozed

  @doc """
  The cron line of a schedule: `:hour` at the start of every hour, `:night` at 03:00, `:week` on
  Mondays at 03:00.

      iex> MishkaAutomation.Knowledge.Sources.cron(:night)
      "0 3 * * *"
  """
  @spec cron(atom()) :: String.t()
  def cron(every), do: Map.get(@crons, every, @crons.night)

  @doc """
  When a source of `every` on `site_id` runs next after `from`, in the site's time zone
  (`MishkaAutomation.SiteClock`), in UTC.
  """
  @spec next_run(atom(), String.t() | nil, DateTime.t()) :: DateTime.t()
  def next_run(every, site_id, from \\ DateTime.utc_now()),
    do: Clock.next(cron(every), SiteClock.zone(site_id), from)

  ## One run

  @doc """
  Runs `source` once, as the person who added it (see the moduledoc), and answers the row as it
  ended. `opts`: `now`, the clock (the system's unless given).
  """
  @spec run(KnowledgeSource.t(), keyword()) :: KnowledgeSource.t()
  def run(%KnowledgeSource{} = source, opts \\ []) do
    now = opts[:now] || DateTime.utc_now()
    meta = %{site_id: source.site_id, source: source.kind, source_id: source.id}

    :telemetry.span(@span, meta, fn ->
      source = wrote(source, %{state: :running})
      {outcome, summary, next_at} = summary(source, now)

      ended =
        wrote(source, %{
          state: :idle,
          last_run: summary,
          last_run_at: now,
          next_run_at: next_at
        })

      {ended,
       Map.merge(meta, %{
         kept: Map.get(summary, "kept", 0) + Map.get(summary, "changed", 0),
         waiting: Map.get(summary, "waiting", 0),
         outcome: outcome
       })}
    end)
  end

  @doc """
  What a run that stopped with an error three times leaves on its row: the sentence, and its next
  time from now.
  """
  @spec failed_changes(KnowledgeSource.t()) :: map()
  def failed_changes(source),
    do: %{
      last_run: %{"sentence" => gettext("It stopped with an error three times.")},
      last_run_at: DateTime.utc_now(),
      next_run_at: next_run(source.every, source.site_id)
    }

  defp summary(source, now) do
    with {:ok, actor} <- actor(source),
         {:ok, module} <- running(source.kind),
         :ok <- not_busy(source, now),
         {:ok, left} <- left(source, now),
         {:ok, found} <- module.entries(source, %{actor: actor, site_id: source.site_id}) do
      kept(source, found, left, actor, now)
    else
      {:snoozed, waiting} ->
        :telemetry.execute(@snoozed, %{count: waiting}, meta(source))

        {:snoozed, Map.put(source.last_run || %{}, "snoozed", true),
         DateTime.add(now, @snooze_minutes, :minute)}

      :capped ->
        :telemetry.execute(@capped, %{count: 0}, meta(source))
        {:capped, %{"capped" => true, "waiting" => waiting_count(source)}, next_day(source, now)}

      {:away, sentence} ->
        away(source, sentence, now)

      {:error, sentence} ->
        {:failed, %{"sentence" => sentence}, next_run(source.every, source.site_id, now)}
    end
  end

  defp away(source, sentence, now) do
    tries = Map.get(source.last_run || %{}, "tries", 0)
    planned = next_run(source.every, source.site_id, now)

    case Enum.at(@again_minutes, tries) do
      nil ->
        {:failed, %{"sentence" => sentence}, planned}

      minutes ->
        soon = DateTime.add(now, minutes, :minute)

        {:failed, %{"sentence" => sentence, "tries" => tries + 1},
         Enum.min([soon, planned], DateTime)}
    end
  end

  defp meta(source), do: %{site_id: source.site_id, source: source.kind, source_id: source.id}

  defp actor(source) do
    case Actor.lookup(%{"id" => source.by_id}) do
      {:ok, %{} = actor} -> {:ok, acting(actor, source.site_id)}
      _gone -> {:error, gettext("Whoever added it is gone.")}
    end
  end

  defp acting(actor, site_id) do
    case AdminSite.master?(actor) do
      true -> AdminSite.acting(actor, site_id)
      false -> actor
    end
  end

  defp running(kind) do
    case Enum.find(Source.running(), &(&1.source.key == kind)) do
      %{module: module} -> {:ok, module}
      nil -> {:error, gettext("No installed source reads this any more.")}
    end
  end

  defp not_busy(source, _now) do
    waiting =
      KnowledgeCapture
      |> Ash.Query.filter(knowledge_source_id == ^source.id and state == :running)
      |> Ash.count!(tenant: source.site_id, authorize?: false)

    if waiting >= @busy, do: {:snoozed, waiting}, else: :ok
  end

  defp left(source, now) do
    since = SiteClock.day_start(source.site_id, now)

    kept =
      KnowledgeSourceEntry
      |> Ash.Query.filter(source_id == ^source.id and kept_at >= ^since)
      |> Ash.count!(tenant: source.site_id, authorize?: false)

    case source.cap - kept do
      left when left > 0 -> {:ok, left}
      _none -> :capped
    end
  end

  defp waiting_count(source) do
    KnowledgeSourceEntry
    |> Ash.Query.filter(source_id == ^source.id and state == :waiting)
    |> Ash.count!(tenant: source.site_id, authorize?: false)
  end

  defp next_day(source, now), do: SiteClock.day_start(source.site_id, now, 1)

  defp kept(source, found, left, actor, now) do
    known = known(source)

    kept_hashes =
      for {_key, %{state: :kept, hash: hash}} <- known,
          is_binary(hash),
          into: MapSet.new(),
          do: hash

    entries = Enum.uniq_by(found.entries, & &1.key)

    {fresh, changed, same} = sorted(entries, known, kept_hashes)
    {now_kept, waiting} = Enum.split(changed ++ fresh, left)
    place = place(source)

    results = Enum.map(now_kept, &keep(&1, known[&1.key], source, actor, place, now))
    failed = Enum.count(results, &(&1 == :failed))
    kept_rows = for {:ok, row} <- results, do: row

    waiting_rows =
      for entry <- waiting,
          not match?(%{state: :kept}, known[entry.key]),
          do: row(source, entry, %{state: :waiting, hash: nil, capture_id: nil, note_id: nil})

    same_rows =
      for entry <- same,
          known[entry.key] == nil,
          do: row(source, entry, %{state: :kept, kept_at: nil, capture_id: nil, note_id: nil})

    write(source, kept_rows ++ waiting_rows ++ same_rows)
    left_out = Map.get(found, :left_out, [])
    gone = if found.complete, do: gone(source, known, entries ++ left_out), else: 0

    summary = %{
      "found" => length(entries),
      "kept" => Enum.count(results, &match?({:ok, %{state: :kept, new: true}}, &1)),
      "changed" => Enum.count(results, &match?({:ok, %{state: :kept, new: false}}, &1)),
      "unchanged" => length(same),
      "waiting" => length(waiting),
      "gone" => gone,
      "failed" => failed + Map.get(found, :failed, 0),
      "refused" => Map.get(found, :refused, 0),
      "left_out" => Enum.frequencies_by(left_out, &to_string(&1.why))
    }

    case waiting do
      [] ->
        {:ran, summary, next_run(source.every, source.site_id, now)}

      waiting ->
        :telemetry.execute(@capped, %{count: length(waiting)}, meta(source))
        {:capped, summary, next_day(source, now)}
    end
  end

  # What a run found, against what the source remembers: new (never kept, waiting, gone, or no
  # row), changed (kept with another hash), and the same (kept with this hash, or a text it
  # already kept under another key).
  defp sorted(entries, known, kept_hashes) do
    sorts = Enum.group_by(entries, &sort(&1, known[&1.key], kept_hashes))
    {Map.get(sorts, :fresh, []), Map.get(sorts, :changed, []), Map.get(sorts, :same, [])}
  end

  defp sort(%{hash: hash}, %{state: :kept, hash: hash}, _kept_hashes), do: :same
  defp sort(_entry, %{state: :kept}, _kept_hashes), do: :changed

  defp sort(entry, _new, kept_hashes),
    do: if(MapSet.member?(kept_hashes, entry.hash), do: :same, else: :fresh)

  defp known(source) do
    KnowledgeSourceEntry
    |> Ash.Query.filter(source_id == ^source.id)
    |> Ash.Query.select([:id, :key, :hash, :state, :capture_id, :note_id])
    |> Ash.stream!(tenant: source.site_id, authorize?: false, batch_size: 1000)
    |> Map.new(&{&1.key, &1})
  end

  defp place(source) do
    case Ash.get(KnowledgeMemory, source.memory_id, tenant: source.site_id, authorize?: false) do
      {:ok, %{kind: :project}} -> :project
      {:ok, %{kind: :shared}} -> :site
      _personal -> :personal
    end
  end

  defp keep(entry, %{state: :kept} = known, source, actor, place, now) do
    with note_id when is_binary(note_id) <- note_of(known, source),
         {:ok, note} <- edited(note_id, entry, source, actor) do
      {:ok,
       row(source, entry, %{
         state: :kept,
         new: false,
         capture_id: known.capture_id,
         note_id: note.id,
         kept_at: now
       })}
    else
      _no_note -> keep(entry, nil, source, actor, place, now)
    end
  end

  defp keep(entry, _known, source, actor, place, now) do
    attrs = %{
      source: entry.source,
      input: entry.input,
      title: entry.title,
      hold_private: source.hold_private,
      asked_place: place,
      memory_id: if(place in [:project, :site], do: source.memory_id),
      knowledge_source_id: source.id
    }

    KnowledgeCapture
    |> Ash.Changeset.for_create(:from_source, attrs,
      actor: actor,
      tenant: source.site_id,
      authorize?: false
    )
    |> Ash.create()
    |> case do
      {:ok, capture} ->
        {:ok,
         row(source, entry, %{
           state: :kept,
           new: true,
           capture_id: capture.id,
           note_id: nil,
           kept_at: now
         })}

      {:error, error} ->
        Logger.info("[mishka_automation] a source's capture was refused: " <> Raised.kinds(error))

        :failed
    end
  end

  defp note_of(%{note_id: note_id}, _source) when is_binary(note_id), do: note_id

  defp note_of(%{capture_id: capture_id}, source) when is_binary(capture_id) do
    case Ash.get(KnowledgeCapture, capture_id, tenant: source.site_id, authorize?: false) do
      {:ok, %{note_id: note_id}} -> note_id
      _gone -> nil
    end
  end

  defp note_of(_known, _source), do: nil

  defp edited(note_id, entry, source, actor) do
    context = %{actor: actor, site_id: source.site_id}

    with {:ok, read} <- Capture.read(entry.source, entry.input, context),
         {:ok, note} <-
           Ash.get(KnowledgeNote, note_id,
             actor: actor,
             tenant: source.site_id,
             load: [current_version: [:left_out]]
           ) do
      {text, left_out} =
        LeftOut.again(
          read.text,
          read.left_out,
          note.current_version && note.current_version.left_out
        )

      note
      |> Ash.Changeset.for_update(
        :edit,
        %{text: text, what_changed: gettext("The page changed.")},
        actor: actor,
        tenant: source.site_id,
        context: %{
          captured: true,
          from_outside: read.words == :outside,
          left_out: left_out,
          dated_on: read.dated_on
        }
      )
      |> Ash.update()
    end
  end

  defp row(source, entry, values) do
    %{
      source_id: source.id,
      key: entry.key,
      title: entry[:title],
      hash: entry.hash,
      writer: entry[:writer],
      state: values.state,
      capture_id: values[:capture_id],
      note_id: values[:note_id],
      kept_at: values[:kept_at],
      seen_at: DateTime.utc_now()
    }
    |> Map.merge(Map.take(values, [:hash]))
    |> then(&if(Map.has_key?(values, :new), do: Map.put(&1, :new, values.new), else: &1))
  end

  defp write(_source, []), do: :ok

  defp write(source, rows) do
    rows
    |> Enum.map(&Map.delete(&1, :new))
    |> Ash.bulk_create!(KnowledgeSourceEntry, :keep,
      tenant: source.site_id,
      authorize?: false,
      return_errors?: true,
      stop_on_error?: true
    )

    :ok
  end

  defp gone(source, known, entries) do
    found = MapSet.new(entries, & &1.key)

    ids =
      for {key, %{state: state, id: id}} <- known,
          state != :gone,
          not MapSet.member?(found, key),
          do: id

    case ids do
      [] ->
        0

      ids ->
        KnowledgeSourceEntry
        |> Ash.Query.filter(id in ^ids)
        |> Ash.bulk_update!(:gone, %{},
          tenant: source.site_id,
          authorize?: false,
          strategy: [:atomic, :stream]
        )

        length(ids)
    end
  end

  defp wrote(source, changes) do
    source
    |> Ash.Changeset.for_update(:ran, changes, tenant: source.site_id, authorize?: false)
    |> Ash.update!()
  end

  ## What the page shows

  @doc """
  What `source` kept over the last seven days, from its captures: `kept` (a note was kept),
  `held` (it waits for a person), `failed`, and `last_at`, when the last one came. One read.
  """
  @spec last_week(KnowledgeSource.t(), DateTime.t()) :: map()
  def last_week(source, now \\ DateTime.utc_now()) do
    since = DateTime.add(now, -7, :day)

    KnowledgeCapture
    |> Ash.Query.filter(knowledge_source_id == ^source.id and inserted_at >= ^since)
    |> Ash.Query.select([:id, :state, :steps, :note_id, :inserted_at])
    |> Ash.read!(tenant: source.site_id, authorize?: false)
    |> Enum.reduce(%{kept: 0, held: 0, failed: 0, last_at: nil}, fn capture, counts ->
      counts
      |> Map.update!(:last_at, &latest(&1, capture.inserted_at))
      |> Map.update!(outcome(capture), &(&1 + 1))
    end)
  end

  defp latest(nil, at), do: at
  defp latest(kept, at), do: if(DateTime.after?(at, kept), do: at, else: kept)

  defp outcome(%{state: :failed}), do: :failed

  defp outcome(capture) do
    case Enum.any?(capture.steps || [], &(&1["said"] == "held")) do
      true -> :held
      false -> :kept
    end
  end
end
