# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Index do
  @moduledoc """
  The `:index` job of a `MishkaAutomation.KnowledgeItem` (queue `knowledge_index`): reads its
  text, parses it (`MishkaAutomation.Knowledge.Parser`, by its media type), lets plugins change
  or skip it, cuts it (`MishkaAutomation.Knowledge.Chunker`), adds its facts
  (`MishkaAutomation.Knowledge.Enricher`) and keeps its pieces through its memory's system
  (`MishkaAutomation.Knowledge.System`: the built-in `MishkaAutomation.KnowledgePiece` rows, or a
  store a plugin added), all in the item's update, in one transaction. No model is needed. While
  no plugin added a store the system is known with no query; with one, the memory's `system` is
  one more read. A store that cannot keep the pieces fails the job, which runs again later.

  ## Idempotent by hash

  Each piece has a hash of its title, heading path, text and language, and a linked record's
  reach tags. A piece whose hash is
  still there keeps its row and its vectors, moved to its new place when it moved;
  pieces that left are deleted (and their vectors with them); only the new ones are inserted, and
  only they are embedded. Two pieces of one item with the
  same hash are kept once. A second run of the same job writes no piece.

  ## Queries

  One job makes at most **nine** queries inside its transaction, and four when nothing changed:

    1. for a note, the note itself, locked until the transaction ends (its state and current
       version);
    2. that version's text, or a linked record read through its source's read action
       (`MishkaAutomation.Knowledge.Source.record/3`; a record that read no longer answers makes
       the item `gone`, and a source whose URL needs its own reads, such as Document's page tree,
       adds those);
    3. the item's pieces (their ids, hashes and places);
    4. one delete of the pieces that left (only when some did);
    5. one read of the memory's pieces that say the same as the new ones (only when there are some), and one update of those;
    6. one insert of the new pieces (only when there are some);
    7. one update of the kept pieces that moved (only when some did);
    8. the item's own update.

  ## Once in a memory

  A piece that says what another note of the same memory says already, under the same headings and for the same readers, is not
  kept twice: that piece remembers this item too (`KnowledgePiece`'s `also`), and a hit on it names both notes. Once it leaves, the
  items it remembered are cut again and keep their own (`MishkaAutomation.Knowledge.System.Postgres.left/2`).

  A failed or skipped note's item makes at most four: the note, the text, one delete of the
  pieces it had (only when it had some), and its update; a gone one three: the note, one delete
  of any piece of it, and its update. `index_test.exs` holds the counts.

  ## Never a piece of a note search must not return

  The job reads its note first and locks its row (`FOR UPDATE`). Every change of a note's life
  (an edit, old, archived, held, moved) updates that row before it touches the item
  (`MishkaAutomation.Resources.Changes.KnowledgeNoteItem`), so the two never interleave: a job
  that read its item while it was stale, then finds its note no longer fresh, ends `:gone` and
  deletes every piece of it, and one whose note was edited since cuts the version that is current
  then. Run again, it does the same and writes nothing more.

  Once it committed, a job that wrote new pieces or deleted some wakes the site's embedding
  spaces (`MishkaAutomation.Knowledge.Embedding.wake/1`): no query while the node keeps the site's
  spaces, else one read of them, and one job a space that embeds, which embeds the new pieces and
  counts the space's pieces and vectors again. A fresh item with new pieces
  also counts toward its site's eval suite (`MishkaAutomation.Knowledge.Eval.noted/1`, one
  update), which runs again once its memories gained the suite's number of notes.

  ## The outcome

    * `:indexed`: fresh, with its pieces and facts.
    * `:failed`: its text could not be read (the parser's sentence), a plugin on
      `"knowledge:item:before_index"` could not run (held on the safe side: "A plugin could not
      check this text."), or it holds a private shape the settings hold back (`:hold`, below) and
      nobody said it may be found (`index_private`). Its pieces are deleted.
    * `:skipped`: a plugin skipped it with a reason. Its pieces are deleted.
    * `:gone`: its note is no longer fresh (old, archived, held), its note's version or its
      record is no longer there. Every piece of it is deleted.

  ## Events and telemetry

    * `"knowledge:item:before_index"`: a plugin is handed `%{site_id, item, title, language,
      blocks, skip: nil}` and may answer other `blocks` or `title` (redact, add), or `skip:` a
      reason;
    * `"knowledge:item:indexed"`, once the transaction is committed: `%{site_id, item, pieces,
      written, kept}`, to react; its answer changes nothing.
    * Span `[:mishka_cms, :automation_knowledge, :index]`: start metadata `site_id`, `source`,
      `memory_id`; stop measurements `written`, `kept`, `dropped` and metadata `outcome` too.
    * Moment `[:mishka_cms, :automation_knowledge, :item, :failed]` (`%{count: 1}`, `site_id`,
      `memory_id`, `source`, `reason`: `:unreadable`, `:plugin`, `:private`, `:error`).

  No event carries a text or a title.

  ## Settings

      config :mishka_automation, MishkaAutomation.Knowledge.Index,
        chunker: "structure",
        target: 300,
        overlap: 30,
        least: 15,
        max: 512,
        hold: [:key, :email, :phone]

  `hold` lists the private shapes that hold an item back (all three by default, as the design
  says); an empty list indexes every text and still records what it found in `private`.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext
  require Ash.Query

  alias MishkaAutomation.Events
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.Knowledge.{Chunker, Enricher, Language, Parser, Source}
  alias MishkaAutomation.Knowledge.System, as: MemorySystem
  alias MishkaAutomation.{KnowledgeNote, KnowledgeNoteVersion}
  alias MishkaAutomation.Resources.Changes.KnowledgeNoteItem
  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaInstaller.Event.Hook

  @span [:mishka_cms, :automation_knowledge, :index]
  @failed [:mishka_cms, :automation_knowledge, :item, :failed]

  @doc "The span of one index job."
  @spec span_event() :: [atom()]
  def span_event, do: @span

  @doc "The telemetry event of an item that could not be indexed."
  @spec failed_event() :: [atom()]
  def failed_event, do: @failed

  @doc "The event a plugin changes or skips an item on, before it is cut."
  @spec before_event() :: String.t()
  def before_event, do: Events.knowledge_item_before_index()

  @doc "The event a plugin hears an item was indexed on."
  @spec indexed_event() :: String.t()
  def indexed_event, do: Events.knowledge_item_indexed()

  @doc "The settings in force (see the moduledoc)."
  @spec settings() :: %{chunker: String.t(), sizes: Chunker.Settings.t(), hold: [atom()]}
  def settings do
    env = Application.get_env(:mishka_automation, __MODULE__, [])

    %{
      chunker: Keyword.get(env, :chunker, "structure"),
      sizes: Chunker.Settings.new(Map.new(Keyword.take(env, [:target, :overlap, :least, :max]))),
      hold: Keyword.get(env, :hold, [:key, :email, :phone])
    }
  end

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Ash.Changeset.before_action(&indexed/1)
    |> Ash.Changeset.after_transaction(fn
      changeset, {:ok, item} ->
        told(changeset, item)
        {:ok, item}

      _changeset, error ->
        error
    end)
  end

  defp indexed(changeset) do
    item = changeset.data
    start = %{site_id: item.site_id, source: item.source, memory_id: item.memory_id}

    :telemetry.span(@span, start, fn ->
      {changes, counts} = run(item)

      changeset
      |> Ash.Changeset.force_change_attributes(changes)
      |> Ash.Changeset.put_context(:knowledge_index, counts)
      |> then(&{&1, Map.delete(counts, :outcome), Map.put(start, :outcome, counts.outcome)})
    end)
  end

  # What the item becomes and what was written; every piece write happens here.
  defp run(item) do
    with {:ok, text, item} <- read(item),
         {:ok, parsed} <-
           Parser.parse(Parser.for_media_type(item.media_type), text, %{
             most_bytes: SiteLimits.page_bytes(item.site_id)
           }),
         {:ok, parsed} <- plugged(item, parsed) do
      kept(item, parsed, text)
    else
      {:gone, sentence} ->
        left(item)
        ended(item, :gone, %{failure: sentence})

      {:skip, reason} ->
        ended(item, :skipped, %{skip_reason: reason, skipped_at: DateTime.utc_now()})

      {:plugin, sentence} ->
        failed(item, :plugin, sentence)

      {:error, sentence} ->
        failed(item, :unreadable, sentence)
    end
  end

  # A linked record is read by the system through its source's read action, so a record that
  # read leaves out (a draft, an unpublished page) is gone; its title, address, reach tags and
  # media type are the record's as it is now.
  defp read(%{source: "note"} = item), do: text(item)

  defp read(%{source: key, record_id: record_id} = item) when is_binary(record_id) do
    with {:ok, source} <- Source.fetch(key),
         {:ok, record} <- Source.record(source, item.site_id, record_id) do
      %{title: title, text: text} = Source.text(source, record)

      {:ok, text,
       %{
         item
         | title: title,
           address: Source.url(source, record, item.site_id),
           reach: Source.reach(source, record),
           media_type: Source.media_type(source.source)
       }}
    else
      :error -> {:gone, gettext("No installed plugin links its records any more.")}
      :gone -> {:gone, gettext("Its record is no longer published.")}
    end
  end

  defp read(_item), do: {:gone, gettext("It has no text to read.")}

  defp left(%{source: "note"}), do: :ok

  defp left(item),
    do:
      :telemetry.execute(KnowledgeNoteItem.gone_event(), %{count: 1}, %{
        site_id: item.site_id,
        memory_id: item.memory_id,
        source: item.source
      })

  # The note is read first and locked until the job's transaction ends: every change of a note's
  # life (an edit, old, archived, held) updates the note's row before it touches its item, so the
  # job and that change never interleave, and the job cuts the version that is current then.
  defp text(%{source: "note", note_id: note_id} = item) when is_binary(note_id) do
    with {:ok, number} <- current(item),
         {:ok, %{text: text, dated_on: dated_on}} <-
           KnowledgeNoteVersion
           |> Ash.Query.filter(note_id == ^note_id and number == ^number)
           |> Ash.Query.select([:text, :dated_on])
           |> Ash.read_one(tenant: item.site_id, authorize?: false) do
      {:ok, text, %{item | version_number: number, dated_on: dated_on}}
    else
      {:gone, sentence} -> {:gone, sentence}
      _gone -> {:gone, gettext("Its note's version is no longer there.")}
    end
  end

  defp text(_item), do: {:gone, gettext("It has no text to read.")}

  defp current(item) do
    KnowledgeNote
    |> Ash.Query.for_read(:engine_read, %{}, tenant: item.site_id, authorize?: false)
    |> Ash.Query.filter(id == ^item.note_id)
    |> Ash.Query.select([:state, :version_number])
    |> Ash.Query.lock(:for_update)
    |> Ash.read_one()
    |> case do
      {:ok, %{state: :fresh, version_number: number}} -> {:ok, number}
      _out -> {:gone, gettext("Its note is no longer one search returns.")}
    end
  end

  defp plugged(item, parsed) do
    data = %{
      site_id: item.site_id,
      item: Map.take(item, [:id, :source, :record_id, :note_id, :memory_id, :media_type]),
      title: item.title || parsed.title,
      language: item.language || parsed.language,
      blocks: parsed.blocks,
      skip: nil
    }

    case Hook.call(before_event(), data, cannot_run: :cannot_run, raised: :raised) do
      %{skip: reason} when is_binary(reason) and reason != "" ->
        {:skip, String.slice(reason, 0, MishkaCmsCore.Skip.reason_max())}

      %{blocks: blocks} = answer when is_list(blocks) ->
        {:ok,
         %{
           title: text_or(answer[:title], data.title),
           language: text_or(answer[:language], data.language),
           blocks: Parser.blocks(blocks, __MODULE__)
         }}

      _cannot ->
        {:plugin, gettext("A plugin could not check this text.")}
    end
  end

  defp text_or(text, _default) when is_binary(text) and text != "", do: text
  defp text_or(_none, default), do: default

  defp kept(item, parsed, text) do
    settings = settings()
    cut = Chunker.pieces(Chunker.for_key(settings.chunker), parsed.blocks, settings.sizes)

    facts =
      Enricher.run(
        %{
          title: parsed.title,
          summary: item.summary,
          language: parsed.language,
          tags: item.tags,
          private: []
        },
        cut,
        %{site_id: item.site_id}
      )

    held = Enum.filter(facts.private, &(&1 in settings.hold))

    case held != [] and not item.index_private do
      true -> failed(item, :private, private_sentence(held), %{private: facts.private})
      false -> written(item, pieces(item, cut, facts), facts, text)
    end
  end

  defp private_sentence(held) do
    names = private_names(held)

    gettext("It looks private (%{names}), so it is held back until a person lets it be found.",
      names: names
    )
  end

  @doc ~s(The private shapes `held` names, as a person reads them: "a key, an email address".)
  @spec private_names([atom()]) :: String.t()
  def private_names(held), do: Enum.map_join(held, ", ", &private_name/1)

  defp private_name(:key), do: gettext("a key")
  defp private_name(:email), do: gettext("an email address")
  defp private_name(:phone), do: gettext("a phone number")

  defp pieces(item, cut, facts) do
    config = Language.search_config(facts.language)

    cut
    |> Enum.map(fn piece ->
      Map.merge(piece, %{
        title: facts.title,
        language: facts.language,
        search_config: config,
        hash: hash([facts.title, piece.heading_path, piece.text, facts.language | reach(item)]),
        same: hash([piece.heading_path, String.slice(piece.text, piece.overlap..-1//1)])
      })
    end)
    |> Enum.uniq_by(& &1.hash)
    |> Enum.with_index()
    |> Enum.map(fn {piece, place} -> Map.merge(copies(item), Map.put(piece, :place, place)) end)
  end

  defp copies(item),
    do:
      Map.take(item, [
        :memory_id,
        :scope,
        :project_id,
        :workflow_id,
        :run_id,
        :step_id,
        :owner_id,
        :reach
      ])
      |> Map.put(:item_id, item.id)

  # A linked record's reach tags are part of its pieces' hash, so a record whose lock changed
  # gets pieces with its new tags; a note has none.
  defp reach(%{reach: []}), do: []
  defp reach(%{reach: reach}), do: [reach]

  defp hash(parts),
    do: :crypto.hash(:sha256, :erlang.term_to_binary(parts)) |> Base.encode16(case: :lower)

  defp written(item, pieces, facts, text) do
    {:ok, counts} =
      item.site_id
      |> MemorySystem.of_memory(item.memory_id)
      |> kept_by(pieces, item)

    changes = %{
      state: :fresh,
      title: facts.title,
      summary: facts.summary,
      language: facts.language,
      tags: facts.tags,
      private: facts.private,
      content_hash: hash([text]),
      pieces_count: length(pieces),
      indexed_at: DateTime.utc_now(),
      failure: nil,
      failed_at: nil
    }

    changes =
      Map.merge(
        changes,
        Map.take(item, [:address, :reach, :media_type, :version_number, :dated_on])
      )

    {changes, Map.put(counts, :outcome, :indexed)}
  end

  defp kept_by(system, pieces, item) do
    case system.keep(pieces, %{site_id: item.site_id, item_id: item.id, note_id: item.note_id}) do
      {:ok, %{written: _written, kept: _kept, dropped: _dropped} = counts} ->
        {:ok, counts}

      {:error, error} ->
        raise "#{inspect(system)} could not keep the pieces: #{Raised.kinds(error)}"
    end
  end

  defp failed(item, reason, sentence, extra \\ %{}) do
    :telemetry.execute(@failed, %{count: 1}, %{
      site_id: item.site_id,
      memory_id: item.memory_id,
      source: item.source,
      reason: reason
    })

    ended(item, :failed, Map.merge(%{failure: sentence, failed_at: DateTime.utc_now()}, extra))
  end

  # An item that ends with no pieces: every one it had is deleted. A gone one deletes them even
  # when it counts none, so a piece a past race left behind goes too.
  defp ended(item, state, changes) do
    dropped = item.pieces_count

    if dropped > 0 or state == :gone,
      do:
        :ok =
          MemorySystem.of_memory(item.site_id, item.memory_id).forget([item.id], %{
            site_id: item.site_id
          })

    {Map.merge(%{state: state, pieces_count: 0}, changes),
     %{outcome: state, written: 0, kept: 0, dropped: dropped}}
  end

  defp told(changeset, item) do
    if item.state == :fresh do
      Hook.call(indexed_event(), %{
        site_id: item.site_id,
        item: Map.take(item, [:id, :source, :record_id, :note_id, :memory_id]),
        pieces: item.pieces_count,
        written: changeset.context[:knowledge_index][:written],
        kept: changeset.context[:knowledge_index][:kept]
      })
    end

    counts = changeset.context[:knowledge_index] || %{}
    written = counts[:written] || 0

    if written > 0 or (counts[:dropped] || 0) > 0,
      do: MishkaAutomation.Knowledge.Embedding.wake(item.site_id)

    if written > 0 and item.state == :fresh,
      do: MishkaAutomation.Knowledge.Eval.noted(item.site_id)

    :ok
  end
end
