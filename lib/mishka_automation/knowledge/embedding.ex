# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Embedding do
  @moduledoc """
  The `:embed` job of a `MishkaAutomation.KnowledgeSpace` (queue `knowledge_embed`): one batch
  of one site's pieces that have no vector in the space, embedded by the space's embedder
  (`MishkaAutomation.Knowledge.Embedder`) and kept (`MishkaAutomation.KnowledgeVector`), and
  then the next batch queued while pieces wait. It also answers what a page shows of a site's
  embeddings (`status/1`, `piece_states/1`) and what a start would cost (`estimate/4`).

  ## One batch

  Jobs of one space take turns (a `:global` lock the job holds until it ends, however it ends), so
  a piece is embedded once. The batch is read and its embedder asked before the job's transaction
  begins: no row is locked while a provider answers, and what the call cost is kept, and its hold
  seen by every other call, whatever becomes of the write. Then the trigger locks the space's
  row and the vectors go in. A batch is the next pieces, by id, after the space's
  `cursor` that have no vector in it, at most `batch` (64 unless the app env names another, and
  never more than the model takes in one call). A piece inserted by an index job that committed
  after a batch read on past its id is found again: the batch reads from five minutes before its
  cursor's time (pieces have time-ordered ids), and every index job that wrote new pieces wakes
  the site's spaces once it commits (`wake/1`). The text embedded is the piece's title and
  heading path above its own text, as the words arm weighs them.

  Its queries: the pieces of the batch, the ones still there once their vectors came back (a note
  edited meanwhile replaced its own), one insert of their vectors, two counts and the space's
  update (tokens, cost, cursor, and its size from the first answer when the model did not say).
  The counts are the space's `pieces` (the site's pieces now) and `embedded` (its vectors now),
  taken after the batch's vectors went in, so a piece replaced or removed since the last batch
  (its vectors go with it) leaves both, and `embedded` is never more than `pieces`. A batch with
  nothing to embed still counts, which is how an index job that only removed pieces brings the
  counts back (it wakes the spaces too). A call to a model provider adds the budget gate's
  queries and its usage row's (`MishkaAutomation.AI.OnProvider`), once a batch. When an embedder counted no tokens,
  the batch's tokens are estimated from the texts it sent, titles and headings too, and its cost is
  those tokens at the model's price. A batch that found pieces queues the next job once it commits (`AshOban.run_trigger/3`),
  so sites take turns on the queue and one large import never starves the others; an hourly sweep
  (`scheduler_cron`) repairs a missed wake.

  ## A budget with no room

  A batch is background work, so one that a budget, a provider's monthly cap or a plugin stops
  (`{:held, sentence}`) waits: nothing was sent, the vectors kept so far stay, `batch_held` says
  why on the space, for Settings to show, and the space's job looks again a minute later, for as
  long as it takes. The next batch that goes clears it.

  A batch's usage row is kept once by the space and its pieces (`embed:<space>:<digest>`), so a
  batch that runs again after a failed write or a crash counts once, and pieces that have their
  vector are never sent again.

  ## Back-pressure

  The queue's limit is the write limit. A provider's "slow down" answer (`{:snooze, seconds}`)
  snoozes the job for that long: nothing of the batch is kept, and it runs again as one batch,
  and it is no failure. A failure, with the embedder's own reason in its sentence, is tried again with a
  growing wait, five times, then kept on the space (`failure`) for Settings to show; the next wake
  tries again. An embedder that cannot be asked at all (it is not installed, no provider is picked, it
  does not offer the model) is not tried again: another try would hear the same, so its sentence is
  kept at once, and the next wake looks once.

  The log says it once: a warning when a space begins to fail (or fails for another reason), and a line
  when it embeds again. A job that runs longer than `job_timeout` (two
  minutes unless the app env names another: well over a provider's answer and the batch's
  writes) is ended and tried again the same way, so a call that hangs never holds a space. Search never waits on the queue: a piece with no
  vector yet is still found by its words.

  ## A change of model

  A space started while another is live builds beside it (`:building`). When a batch finds no
  piece left, it is whole: `"knowledge:space:before_swap"` is handed `%{site_id, space, live,
  hold: nil}` and a plugin may answer a sentence in `hold` to keep it waiting (a plugin that
  cannot run holds it too, on the safe side; the hourly sweep asks again). Otherwise one update
  of both rows makes it live and retires the old one (`swap/1`), every node forgets the old
  one, and the old vectors are deleted by its `:purge` job `purge_after_seconds` later (120
  unless the app env names another), so a search that took the old space a moment before still
  reads its vectors. Search never answers from no space while a model changes.

  ## Events and telemetry

    * `"knowledge:space:before_swap"`, above;
    * span `[:mishka_cms, :automation_knowledge, :embed]` around each call to the embedder
      (`MishkaAutomation.Knowledge.Embedder.span_event/0`);
    * moment `[:mishka_cms, :automation_knowledge, :space, :swapped]`, `%{count: 1}`, with
      `site_id`, `space_id`, `retired` (the ids of the spaces it replaced), `embedder`, `model`;
    * moment `[:mishka_cms, :automation_knowledge, :space, :held]`, `%{count: 1}`, with `site_id`,
      `space_id`.

  ## Settings

      config :mishka_automation, MishkaAutomation.Knowledge.Embedding,
        batch: 64,
        purge_after_seconds: 120,
        job_timeout: 120_000
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query
  require Logger

  alias MishkaAutomation.{Events, KnowledgePiece, KnowledgeSpace, KnowledgeVector, Spend}
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.Knowledge.{Embedder, Eval, Spaces, Tokens}
  alias MishkaInstaller.Event.Hook

  @swapped [:mishka_cms, :automation_knowledge, :space, :swapped]
  @held [:mishka_cms, :automation_knowledge, :space, :held]
  @window_ms 5 * 60 * 1000
  @look_again 60
  @most 1.2

  @doc "Where a plugin registers to keep a whole space from going live (see the moduledoc)."
  @spec before_swap_event() :: String.t()
  def before_swap_event, do: Events.knowledge_space_before_swap()

  @doc "The telemetry event of a space that went live in place of another."
  @spec swapped_event() :: [atom()]
  def swapped_event, do: @swapped

  @doc "The telemetry event of a whole space a plugin held."
  @spec held_event() :: [atom()]
  def held_event, do: @held

  @doc "The settings in force (see the moduledoc)."
  @spec settings() :: %{
          batch: pos_integer(),
          purge_after_seconds: non_neg_integer(),
          job_timeout: pos_integer()
        }
  def settings do
    env = Application.get_env(:mishka_automation, __MODULE__, [])

    %{
      batch: Keyword.get(env, :batch, 64),
      purge_after_seconds: Keyword.get(env, :purge_after_seconds, 120),
      job_timeout: Keyword.get(env, :job_timeout, 120_000)
    }
  end

  @doc "How long one embed job may run before it is ended and tried again, in milliseconds."
  @spec job_timeout(Oban.Job.t()) :: pos_integer()
  def job_timeout(_job), do: settings().job_timeout

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Ash.Changeset.before_transaction(&batch/1)
    |> Ash.Changeset.before_action(&written/1)
    |> Ash.Changeset.after_transaction(fn changeset, result ->
      done(changeset.data)

      case result do
        {:ok, space} ->
          told(space, changeset.data.failure)
          next(space, changeset.context[:knowledge_embed])

        {:error, error} ->
          logged(error, changeset.data)
      end

      result
    end)
  end

  # The jobs of one space take turns, on every node: the lock goes with the job when it is ended.
  defp turn(space), do: :global.set_lock({{__MODULE__, space.id}, self()}, nodes())
  defp done(space), do: :global.del_lock({{__MODULE__, space.id}, self()}, nodes())
  defp nodes, do: [node() | Node.list()]

  # The batch and its vectors, before the transaction: no row is locked while the embedder answers.
  defp batch(%{data: space} = changeset) do
    turn(space)

    with {:ok, embedder, model} <- usable(space),
         size = min(settings().batch, model.max_batch),
         pieces = waiting(space, size),
         {:ok, answer} <- embedded(pieces, embedder, model, space) do
      Ash.Changeset.put_context(changeset, :knowledge_batch, %{
        pieces: pieces,
        answer: answer,
        model: model,
        full?: length(pieces) == size
      })
    else
      {:held, sentence} ->
        Ash.Changeset.put_context(changeset, :knowledge_batch, %{held: sentence})

      {:snooze, seconds} ->
        Ash.Changeset.add_error(
          changeset,
          AshOban.Errors.SnoozeJob.exception(snooze_for: seconds)
        )

      {:unusable, sentence} ->
        Ash.Changeset.put_context(changeset, :knowledge_batch, %{unusable: sentence})

      {:error, sentence} ->
        failed(changeset, sentence)
    end
  end

  @doc """
  The embedder of `space` with its model, or `{:unusable, sentence}` when neither can be asked now:
  it is not installed, no provider is picked, or it does not offer the model.
  """
  @spec usable(KnowledgeSpace.t()) :: {:ok, module(), map()} | {:unusable, String.t()}
  def usable(space) do
    with {:ok, embedder} <- installed(space),
         {:ok, model} <- model(embedder, space) do
      {:ok, embedder, model}
    else
      {:error, sentence} -> {:unusable, sentence}
    end
  end

  defp installed(space) do
    case Embedder.fetch(space.embedder) do
      {:ok, embedder} -> {:ok, embedder}
      :error -> {:error, gettext("Its embedder is not installed now.")}
    end
  end

  defp model(embedder, space) do
    case Embedder.model(embedder, space, space.model) do
      {:ok, model} -> {:ok, model}
      {:error, sentence} -> {:error, sentence}
      :error -> {:error, gettext("Its embedder does not offer this model now.")}
    end
  end

  # The next pieces of the site with no vector in the space, by id, from a little before the
  # space's cursor (see the moduledoc).
  defp waiting(space, size) do
    KnowledgePiece
    |> Ash.Query.filter(not exists(vectors, space_id == ^space.id))
    |> floor(space.cursor)
    |> Ash.Query.select([:id, :title, :heading_path, :text, :tokens])
    |> Ash.Query.sort(id: :asc)
    |> Ash.Query.limit(size)
    |> Ash.read!(tenant: space.site_id, authorize?: false)
  end

  defp floor(query, nil), do: query

  defp floor(query, cursor) do
    from = min(cursor, since(System.os_time(:millisecond) - @window_ms))
    Ash.Query.filter(query, id > ^from)
  end

  # The smallest time-ordered id of `ms`: its 48 bits of time and nothing else.
  defp since(ms), do: Ecto.UUID.load!(<<ms::48, 0::80>>)

  defp embedded([], _embedder, _model, _space), do: {:ok, nil}

  defp embedded(pieces, embedder, model, space) do
    texts = Enum.map(pieces, &text(&1, model.max_tokens))
    key = Enum.join(["embed", space.id, pieces |> Enum.map(& &1.id) |> Spend.digest()], ":")
    who = %{key: key, started_by_kind: :event}

    Embedder.embed(embedder, texts, :document, space, model, who)
  end

  @doc """
  The text a piece is embedded by: its title and heading path above its own text, at most about
  `max_tokens` tokens of it.
  """
  @spec text(map(), pos_integer()) :: String.t()
  def text(piece, max_tokens) do
    head =
      [piece.title | piece.heading_path] |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join(" > ")

    [head, piece.text]
    |> Enum.reject(&(&1 == ""))
    |> Enum.join("\n\n")
    |> String.slice(0, max_tokens * 3)
  end

  # The batch's answer on the space, in the job's transaction: `data` is the space as it is now.
  defp written(%{context: %{knowledge_batch: batch}} = changeset), do: written(batch, changeset)

  defp written(%{held: sentence}, changeset) do
    changeset
    |> Ash.Changeset.force_change_attribute(:batch_held, String.slice(sentence, 0, 500))
    |> Ash.Changeset.put_context(:knowledge_embed, %{count: 0, held?: true})
  end

  defp written(%{unusable: sentence}, changeset) do
    changeset
    |> Ash.Changeset.force_change_attributes(broken(sentence))
    |> Ash.Changeset.put_context(:knowledge_embed, %{count: 0, unusable?: true})
  end

  # No piece waits and its embedder can be asked, so what failed before is over.
  defp written(%{pieces: []}, %{data: space} = changeset) do
    changeset
    |> Ash.Changeset.force_change_attributes(counts(space))
    |> Ash.Changeset.force_change_attributes(%{failure: nil, batch_held: nil})
    |> Ash.Changeset.put_context(:knowledge_embed, %{count: 0, full?: false})
  end

  defp written(%{pieces: pieces, answer: %{vectors: vectors}} = batch, %{data: space} = changeset) do
    dimensions = space.dimensions || length(hd(vectors))
    answer = counted(batch.answer, pieces, batch.model)
    here = here(pieces, space)

    for {piece, vector} <- Enum.zip(pieces, vectors), MapSet.member?(here, piece.id) do
      %{space_id: space.id, piece_id: piece.id, dimensions: dimensions, embedding: vector}
    end
    |> kept(space)

    changeset
    |> Ash.Changeset.force_change_attributes(counts(space))
    |> Ash.Changeset.force_change_attributes(%{
      tokens: space.tokens + answer.tokens,
      cost: Decimal.add(space.cost, cost(answer.cost)),
      cursor: List.last(pieces).id,
      dimensions: dimensions,
      failure: nil,
      batch_held: nil
    })
    |> Ash.Changeset.put_context(:knowledge_embed, %{
      count: length(pieces),
      full?: batch.full?,
      sized?: is_nil(space.dimensions)
    })
  end

  # The pieces of the batch that are still there, held until the job's transaction ends: one a
  # note's edit replaced while the embedder answered gets no vector, and the others keep theirs.
  defp here(pieces, space) do
    ids = Enum.map(pieces, & &1.id)

    KnowledgePiece
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.select([:id])
    |> Ash.Query.lock("FOR KEY SHARE")
    |> Ash.read!(tenant: space.site_id, authorize?: false)
    |> MapSet.new(& &1.id)
  end

  # The site's pieces now and the space's vectors, counted in the batch's transaction after its
  # vectors went in, so a piece replaced or removed since (its vectors with it) is not counted.
  defp counts(space) do
    vectors = Ash.Query.filter(KnowledgeVector, space_id == ^space.id)

    %{
      pieces: Ash.count!(KnowledgePiece, tenant: space.site_id, authorize?: false),
      embedded: Ash.count!(vectors, tenant: space.site_id, authorize?: false)
    }
  end

  # An embedder that counted no tokens: an estimate of the texts it was sent, at the model's price.
  defp counted(%{tokens: 0} = answer, pieces, model) do
    tokens = Enum.sum_by(pieces, &(&1 |> text(model.max_tokens) |> Tokens.estimate()))

    case model[:price] do
      price when is_number(price) -> %{answer | tokens: tokens, cost: tokens * price / 1_000_000}
      _unknown -> %{answer | tokens: tokens}
    end
  end

  defp counted(answer, _pieces, _model), do: answer

  defp failed(changeset, sentence),
    do:
      Ash.Changeset.add_error(
        changeset,
        Ash.Error.Changes.InvalidChanges.exception(fields: [:embedder], message: sentence)
      )

  @doc "What a space keeps of a batch that could not be embedded, `sentence` the reason."
  @spec broken(String.t()) :: map()
  def broken(sentence), do: %{failure: String.slice(sentence, 0, 500), batch_held: nil}

  @doc """
  Logs that `space` began to fail, or embeds again, when its `failure` is another one than `before`:
  one line for each change, however often its job runs in between. Every node then reads its spaces
  again (`MishkaAutomation.Knowledge.Spaces.forget/1`), so Knowledge says it at once.
  """
  @spec told(KnowledgeSpace.t(), String.t() | nil) :: :ok
  def told(%{failure: same}, same), do: :ok

  def told(%{failure: nil} = space, _before) do
    Logger.info("[Knowledge] Space #{named(space)} embeds again.")
    Spaces.forget(space.site_id)
  end

  def told(space, _before) do
    Logger.warning(
      "[Knowledge] Space #{named(space)} does not embed; the space says why. Its next look is at the next change of a note, and once an hour."
    )

    Spaces.forget(space.site_id)
  end

  defp named(space), do: "#{space.id} (#{space.model}, site #{space.site_id})"

  # The trigger logs nothing itself (`log_errors? false`): a batch its embedder refused is told once
  # its tries are over (`told/2`), and a wait or a space that is retired now is no failure.
  defp logged(error, space) do
    expected? =
      error |> Ash.Error.to_error_class() |> Map.fetch!(:errors) |> Enum.any?(&expected?/1)

    if !expected? do
      Logger.error(
        "[Knowledge] A batch of space #{space.id} (site #{space.site_id}) broke: #{Raised.kinds(error)}"
      )
    end
  end

  defp expected?(%Ash.Error.Changes.InvalidChanges{fields: [:embedder]}), do: true
  defp expected?(%AshOban.Errors.SnoozeJob{}), do: true
  defp expected?(%AshOban.Errors.TriggerNoLongerApplies{}), do: true
  defp expected?(_error), do: false

  defp cost(cost) when is_float(cost), do: Decimal.from_float(cost)
  defp cost(cost) when is_integer(cost), do: Decimal.new(cost)
  defp cost(_none), do: Decimal.new(0)

  defp kept([], _space), do: :ok

  defp kept(rows, space) do
    %Ash.BulkResult{status: :success} =
      Ash.bulk_create(rows, KnowledgeVector, :keep,
        tenant: space.site_id,
        authorize?: false,
        return_records?: false,
        return_errors?: true,
        batch_size: 500
      )

    :ok
  end

  # After the batch committed: another look in a minute when it was held, none before the next wake
  # when its embedder cannot be asked, the next batch while pieces wait, else the swap of a whole space.
  defp next(_space, %{unusable?: true}), do: :ok

  defp next(space, %{held?: true}),
    do: AshOban.run_trigger(space, :embed, tenant: space.site_id, schedule_in: @look_again)

  defp next(space, %{count: count, full?: true} = done) when count > 0 do
    if done[:sized?], do: Spaces.forget(space.site_id)
    AshOban.run_trigger(space, :embed, tenant: space.site_id)
  end

  defp next(%{state: :building} = space, _done), do: swap(space)

  defp next(space, %{sized?: true}), do: Spaces.forget(space.site_id)
  defp next(_space, _done), do: :ok

  @doc """
  Swaps `space`, a whole space that is building, in for its site's live one in one update of both
  rows, unless the site's Knowledge eval suite holds it until a run on it passes
  (`MishkaAutomation.Knowledge.Eval.gate/1`) or a plugin on `"knowledge:space:before_swap"`
  holds it (see the moduledoc). Answers `:ok` once it is live, or `{:held, sentence}`.
  """
  @spec swap(KnowledgeSpace.t()) :: :ok | {:held, String.t()}
  def swap(%KnowledgeSpace{} = space) do
    Spaces.forget(space.site_id)

    with :go <- Eval.gate(space),
         nil <- held(space, Spaces.live(space.site_id)) do
      swapped(space)
    else
      {:held, sentence} -> hold(space, sentence)
      sentence -> hold(space, sentence)
    end
  end

  defp held(space, live) do
    data = %{site_id: space.site_id, space: about(space), live: live && about(live), hold: nil}

    case Hook.call(before_swap_event(), data, cannot_run: :cannot_run, raised: :raised) do
      %{hold: nil} ->
        nil

      %{hold: sentence} when is_binary(sentence) and sentence != "" ->
        String.slice(sentence, 0, 500)

      _cannot ->
        gettext("A plugin could not check this space.")
    end
  end

  defp about(space),
    do: Map.take(space, [:id, :embedder, :model, :dimensions, :pieces, :embedded, :tokens, :cost])

  defp swapped(space) do
    %Ash.BulkResult{status: :success, records: records} =
      KnowledgeSpace
      |> Ash.Query.filter((id == ^space.id and state == :building) or state == :live)
      |> Ash.bulk_update(:swap, %{live_id: space.id},
        tenant: space.site_id,
        authorize?: false,
        strategy: :atomic,
        notify?: true,
        return_records?: true,
        return_errors?: true
      )

    retired = for %{state: :retired} = old <- records, do: old
    Spaces.forget(space.site_id)
    Enum.each(retired, &purge_later/1)

    :telemetry.execute(@swapped, %{count: 1}, %{
      site_id: space.site_id,
      space_id: space.id,
      retired: Enum.map(retired, & &1.id),
      embedder: space.embedder,
      model: space.model
    })

    Eval.went_live(space)
  end

  @doc """
  Holds `space`, a space that is building, with `sentence`: why it does not go live yet. The
  hourly sweep tries it again.
  """
  @spec hold(KnowledgeSpace.t(), String.t()) :: {:held, String.t()}
  def hold(space, sentence) do
    space
    |> Ash.Changeset.for_update(:hold, %{held: sentence},
      tenant: space.site_id,
      authorize?: false
    )
    |> Ash.update!()

    :telemetry.execute(@held, %{count: 1}, %{site_id: space.site_id, space_id: space.id})
    {:held, sentence}
  end

  @doc """
  Queues the `:purge` of a retired space's vectors `purge_after_seconds` from now (see the
  moduledoc).
  """
  @spec purge_later(KnowledgeSpace.t()) :: :ok
  def purge_later(space) do
    AshOban.run_trigger(space, :purge,
      tenant: space.site_id,
      schedule_in: settings().purge_after_seconds
    )

    :ok
  end

  @doc """
  Wakes the spaces of `site_id` that embed (building or live), after an index job wrote new
  pieces: no read while the node keeps them (`MishkaAutomation.Knowledge.Spaces.active/1`), and
  one job a space unless one waits already.
  """
  @spec wake(String.t()) :: :ok
  def wake(site_id) do
    site_id
    |> Spaces.active()
    |> Enum.each(&AshOban.run_trigger(&1, :embed, tenant: site_id))
  end

  @doc """
  What a page shows of `site_id`'s embeddings: `mode` (`:words` with no live space, else
  `:hybrid`), the site's `pieces`, and for its `live` and `building` spaces (or nil) the space,
  how many of the pieces it `embedded`, their `share` in percent (one decimal) and how many are
  `waiting`. Three queries, and one more while a space builds.
  """
  @spec status(String.t()) :: map()
  def status(site_id) do
    spaces =
      KnowledgeSpace
      |> Ash.Query.filter(state in [:building, :live])
      |> Ash.read!(tenant: site_id, authorize?: false)

    pieces = Ash.count!(KnowledgePiece, tenant: site_id, authorize?: false)
    live = Enum.find(spaces, &(&1.state == :live))

    %{
      mode: if(live, do: :hybrid, else: :words),
      pieces: pieces,
      live: progress(live, pieces),
      building: spaces |> Enum.find(&(&1.state == :building)) |> progress(pieces)
    }
  end

  defp progress(nil, _pieces), do: nil

  defp progress(space, pieces) do
    embedded =
      KnowledgeVector
      |> Ash.Query.filter(space_id == ^space.id)
      |> Ash.count!(tenant: space.site_id, authorize?: false)

    %{
      space: space,
      embedded: embedded,
      waiting: max(pieces - embedded, 0),
      share: if(pieces == 0, do: 100.0, else: Float.floor(embedded * 100 / pieces, 1))
    }
  end

  @doc """
  Whether each of `pieces`, `{site_id, piece_id}`, has its vector in its site's live space:
  `:embedded` or `:waiting`, or `:words` where the site has no live space. One query, for pieces of one
  site, and one more for pieces of several.
  """
  @spec piece_states([{String.t(), String.t()}]) :: %{
          String.t() => :embedded | :waiting | :words
        }
  def piece_states(pieces) do
    site_ids = pieces |> Enum.map(&elem(&1, 0)) |> Enum.uniq()
    spaces = live_of(site_ids)
    space_ids = for {_site_id, %{id: id}} <- spaces, do: id
    embedded = pieces |> embedded_of(space_ids, site_ids) |> MapSet.new()

    Map.new(pieces, fn {site_id, piece_id} ->
      cond do
        is_nil(spaces[site_id]) -> {piece_id, :words}
        MapSet.member?(embedded, piece_id) -> {piece_id, :embedded}
        true -> {piece_id, :waiting}
      end
    end)
  end

  defp live_of([site_id]), do: %{site_id => Spaces.live(site_id)}
  defp live_of([]), do: %{}
  defp live_of(_several), do: Map.new(Spaces.every_live(), &{&1.site_id, &1})

  defp embedded_of(_pieces, [], _site_ids), do: []

  defp embedded_of(pieces, space_ids, site_ids) do
    piece_ids = Enum.map(pieces, &elem(&1, 1))
    tenant = if match?([_one], site_ids), do: hd(site_ids)

    KnowledgeVector
    |> Ash.Query.for_read(:engine_read, %{}, tenant: tenant, authorize?: false)
    |> Ash.Query.filter(space_id in ^space_ids and piece_id in ^piece_ids)
    |> Ash.Query.select([:piece_id])
    |> Ash.read!(page: false)
    |> Enum.map(& &1.piece_id)
  end

  @doc """
  What starting `site_id` on `embedder_key`'s model `model_id` would embed and cost, before a
  person confirms: the site's `pieces`, about how many `tokens` they are with the title and the
  headings each is sent with, and the most they should be (`tokens_most`), the `cost` and the
  `cost_most` in dollars from the model's price (nil when its price is not known), the model's
  `dimensions` and whether that size is searched through an index (`indexed?`). One query.

  Every model counts tokens in its own way, so this is a token for each four bytes, which holds for
  scripts whose letters are more than a byte too, and a fifth more at most: 8,507 pieces of an
  English site were estimated at 582,000 and at most 699,000, and billed as 633,648.
  """
  @spec estimate(String.t(), String.t(), String.t(), map()) :: {:ok, map()} | {:error, String.t()}
  def estimate(site_id, embedder_key, model_id, settings \\ %{}) do
    with {:ok, embedder} <- installed(%{embedder: embedder_key}),
         {:ok, model} <- model(embedder, %{site_id: site_id, settings: settings, model: model_id}) do
      %{pieces: pieces, bytes: bytes} =
        Ash.aggregate!(
          KnowledgePiece,
          [{:pieces, :count}, {:bytes, :sum, field: :sent_bytes}],
          tenant: site_id,
          authorize?: false
        )

      tokens = ceil((bytes || 0) / 4)
      most = ceil(tokens * @most)

      {:ok,
       %{
         pieces: pieces,
         tokens: tokens,
         tokens_most: most,
         cost: priced(tokens, model[:price]),
         cost_most: priced(most, model[:price]),
         dimensions: model.dimensions,
         indexed?: is_nil(model.dimensions) or KnowledgeVector.indexed?(model.dimensions)
       }}
    end
  end

  defp priced(tokens, price) when is_number(price), do: tokens * price / 1_000_000
  defp priced(_tokens, _unknown), do: nil
end

defmodule MishkaAutomation.Knowledge.Embedding.Failed do
  @moduledoc """
  The `:embed_failed` change of a `MishkaAutomation.KnowledgeSpace`: once a batch failed its
  tries, keeps the sentence of why on the space (`failure`), for Settings to show, and logs it when it
  is news (`MishkaAutomation.Knowledge.Embedding.told/2`). The next wake tries again.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.Embedding

  @impl true
  def change(changeset, _opts, _context) do
    sentence =
      changeset
      |> Ash.Changeset.get_argument(:error)
      |> sentence()

    changeset
    |> Ash.Changeset.force_change_attributes(Embedding.broken(sentence))
    |> Ash.Changeset.after_transaction(fn
      changeset, {:ok, space} = result ->
        Embedding.told(space, changeset.data.failure)
        result

      _changeset, result ->
        result
    end)
  end

  defp sentence(%Ash.Error.Changes.InvalidChanges{message: message}) when is_binary(message),
    do: message

  defp sentence(%{errors: errors}) when is_list(errors),
    do: Enum.find_value(errors, &found/1) || gettext("Its last batch could not be embedded.")

  defp sentence(_error), do: gettext("Its last batch could not be embedded.")

  defp found(%Ash.Error.Changes.InvalidChanges{message: message}) when is_binary(message),
    do: message

  defp found(_error), do: nil
end
