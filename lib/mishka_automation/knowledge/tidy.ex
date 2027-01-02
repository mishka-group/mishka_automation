# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Tidy do
  @moduledoc """
  "Clean what is here": the cleaners (`MishkaAutomation.Knowledge.Cleaner`) over the notes a memory of the built-in system
  keeps already, which were captured before there were any.

    * `preview/3` says first what would change: how many of the captured notes, for which reasons, with a few examples. It
      writes nothing.
    * `MishkaAutomation.KnowledgeMemory :clean` starts the job and `run/1` is that job, as the person who pressed it, with their
      rights on each note. A note that loses something gets a new version with what was left out, as a capture does; every
      other one stays as it is. Then the memory's notes are cut into pieces again, so short pieces join and the same words
      are kept once.
    * `:undo_clean` puts the version before the cleaning back, as a new one, of each note that nobody changed since.

  Only captured notes are read: a page, a file, an entry of a source. A note a person typed and a chat message are never cleaned.
  What stands on most notes of one site (`MishkaAutomation.Knowledge.Cleaner.frames/1`) is its frame, as in a crawl.

  The notes are read twice in batches, and never all at once. Telemetry:
  `[:mishka_cms, :automation_knowledge, :tidy]`, a span with `site_id`, `memory_id`, `action` and the `changed` and `refused` notes.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Engine.Actor
  alias MishkaAutomation.Knowledge.{Capture, Cleaner, LeftOut, Parser}
  alias MishkaAutomation.{KnowledgeItem, KnowledgeMemory, KnowledgeNote, KnowledgeNoteVersion}
  alias MishkaAutomation.{KnowledgeSourceEntry, Plugins, Scope}
  alias MishkaCmsCore.Accounts.AdminSite

  @span [:mishka_cms, :automation_knowledge, :tidy]
  @batch 200
  @examples 3

  @typedoc "What a cleaning would change: the captured notes read, how many change, the blocks left out by reason, and examples."
  @type preview :: %{
          notes: non_neg_integer(),
          changed: non_neg_integer(),
          whys: %{String.t() => pos_integer()},
          examples: [%{title: String.t(), text: String.t()}]
        }

  @doc "What cleaning the memory `id` of `site_id` would change, as far as `actor` may read its notes."
  @spec preview(String.t(), String.t(), map()) :: preview()
  def preview(id, site_id, actor) do
    frames = frames(id, site_id, actor)
    none = %{notes: 0, changed: 0, whys: %{}, examples: []}

    id
    |> captured(site_id, actor)
    |> Enum.reduce(none, fn note, so_far ->
      so_far = %{so_far | notes: so_far.notes + 1}

      case cleaned(note, frames) do
        nil -> so_far
        cleaned -> counted(so_far, note, cleaned.new)
      end
    end)
    |> Map.update!(:examples, &Enum.reverse/1)
  end

  defp counted(so_far, note, new) do
    whys =
      new
      |> Enum.frequencies_by(& &1["why"])
      |> Map.merge(so_far.whys, fn _why, a, b -> a + b end)

    examples =
      case {so_far.examples, new} do
        {examples, [%{"text" => text} | _more]} when length(examples) < @examples ->
          [%{title: note.title, text: text} | examples]

        {examples, _enough_or_none} ->
          examples
      end

    %{so_far | changed: so_far.changed + 1, whys: whys, examples: examples}
  end

  @doc """
  The job of `MishkaAutomation.KnowledgeMemory :tidy`: cleans the memory, or undoes its last cleaning, and answers what the
  memory keeps of it in `tidied`. Run again after an error it goes on: a note that was cleaned has nothing left to clean.
  """
  @spec run(KnowledgeMemory.t()) :: map()
  def run(%{tidy: action, tidied: tidied} = memory) do
    meta = %{site_id: memory.site_id, memory_id: memory.id, action: action}

    :telemetry.span(@span, meta, fn ->
      done =
        case actor(tidied["by_id"], memory.site_id) do
          {:ok, actor} -> done(action, memory, actor)
          :error -> %{"sentence" => gettext("Whoever asked for it is gone.")}
        end

      counts = %{changed: done["changed"] || 0, refused: done["refused"] || 0}
      {Map.merge(tidied, Map.put(done, "at", now())), Map.merge(meta, counts)}
    end)
  end

  @doc "What a memory keeps of a cleaning that stopped with an error three times."
  @spec failed(map()) :: map()
  def failed(tidied) do
    Map.merge(tidied, %{
      "at" => now(),
      "sentence" => gettext("It stopped with an error three times.")
    })
  end

  defp done(:clean, memory, actor) do
    frames = frames(memory.id, memory.site_id, actor)

    counts =
      memory.id
      |> captured(memory.site_id, actor)
      |> Stream.map(&{&1, cleaned(&1, frames)})
      |> Stream.reject(fn {_note, cleaned} -> is_nil(cleaned) end)
      |> Enum.frequencies_by(fn {note, cleaned} ->
        input = %{
          text: cleaned.text,
          opened_version: note.version_number,
          what_changed: gettext("Cleaned: {$n} left out.", n: length(cleaned.new))
        }

        edited(note, input, actor, %{
          left_out: cleaned.left_out,
          dated_on: note.current_version.dated_on,
          cleaning_id: memory.tidied["id"]
        })
      end)

    :ok = cut_again(memory)
    %{"changed" => changed(memory), "refused" => Map.get(counts, :refused, 0)}
  end

  defp done(:undo, memory, actor) do
    counts =
      KnowledgeNoteVersion
      |> Ash.Query.filter(cleaning_id == ^memory.tidied["id"] and number == note.version_number)
      |> Ash.Query.select([:id, :note_id, :number])
      |> Ash.stream!(tenant: memory.site_id, actor: actor, batch_size: @batch)
      |> Enum.frequencies_by(&undone(&1, memory.site_id, actor))

    %{"undone" => Map.get(counts, :changed, 0), "refused" => Map.get(counts, :refused, 0)}
  end

  # Counted from the versions, so a job that runs again after an error says all of them.
  defp changed(memory) do
    KnowledgeNoteVersion
    |> Ash.Query.filter(cleaning_id == ^memory.tidied["id"])
    |> Ash.count!(tenant: memory.site_id, authorize?: false)
  end

  defp undone(%{note_id: id, number: number}, site_id, actor) do
    opts = [tenant: site_id, actor: actor]

    with {:ok, note} <- Ash.get(KnowledgeNote, id, opts),
         {:ok, %{} = before} <-
           KnowledgeNoteVersion
           |> Ash.Query.filter(note_id == ^id and number == ^(number - 1))
           |> Ash.read_one(opts) do
      input = %{
        text: before.text,
        opened_version: number,
        what_changed: gettext("The cleaning was undone.")
      }

      edited(note, input, actor, %{left_out: before.left_out, dated_on: before.dated_on})
    else
      _gone_or_refused -> :refused
    end
  end

  defp edited(note, input, actor, context) do
    case Scope.update(note, :edit, input, actor, context: Map.put(context, :keeps_private, true)) do
      {:ok, _note} -> :changed
      {:error, _refused_or_changed_meanwhile} -> :refused
    end
  end

  # The pieces of every note are cut by today's rules when its index job comes, within minutes.
  defp cut_again(memory) do
    %Ash.BulkResult{status: :success} =
      KnowledgeItem
      |> Ash.Query.filter(memory_id == ^memory.id and state == :fresh and not is_nil(note_id))
      |> Ash.bulk_update(:again, %{},
        tenant: memory.site_id,
        authorize?: false,
        strategy: :atomic,
        return_errors?: true
      )

    :ok
  end

  defp captured(id, site_id, actor) do
    KnowledgeNote
    |> Ash.Query.filter(memory_id == ^id and state == :fresh)
    |> Ash.Query.filter(
      kind in [:web_page, :file] or exists(KnowledgeSourceEntry, note_id == parent(id))
    )
    |> Ash.Query.load(current_version: [:text, :left_out, :dated_on])
    |> Ash.stream!(tenant: site_id, actor: actor, batch_size: @batch)
    |> Stream.filter(& &1.current_version)
  end

  defp frames(id, site_id, actor) do
    id
    |> captured(site_id, actor)
    |> Stream.map(&{host(&1), blocks(&1.current_version.text)})
    |> Cleaner.frames()
  end

  # A page's source is its address without "https://"; a file's is its name, which is no site's.
  defp host(%{source: source}) when is_binary(source) do
    case String.split(source, "/", parts: 2) do
      [host, _path] -> host
      [_name] -> nil
    end
  end

  defp host(_note), do: nil

  defp blocks(text) do
    case Parser.parse(Parser.Markdown, text) do
      {:ok, %{blocks: blocks}} -> blocks
      {:error, _not_read} -> []
    end
  end

  # What a note becomes, or nil when it stays: nothing was found, or nothing else is in it.
  defp cleaned(%{current_version: %{text: text, left_out: before}} = note, frames) do
    blocks = blocks(text)

    context = %{
      title: note.title,
      language: note.language,
      address: note.source,
      frame: Map.get(frames, host(note), MapSet.new())
    }

    case Cleaner.run(blocks, context, Plugins.all(:knowledge_cleaners), LeftOut.seed(before)) do
      %{blocks: kept} when kept in [[], blocks] -> nil
      cleaned -> cleaned.blocks |> Capture.markdown() |> again(cleaned, before, text)
    end
  end

  # What a person brought back stays in the text.
  defp again(markdown, cleaned, before, text) do
    case LeftOut.again(markdown, LeftOut.of(cleaned), before) do
      {^text, _left_out} ->
        nil

      {kept, left_out} ->
        left_out = LeftOut.with_back(left_out, before)
        back = for %{"back" => true, "text" => words} <- left_out, do: words
        found = Enum.filter(cleaned.left_out, &is_map_key(&1, :block))
        new = %{left_out: found} |> LeftOut.of() |> Enum.reject(&(&1["text"] in back))
        %{text: kept, left_out: left_out, new: new}
    end
  end

  defp actor(id, site_id) do
    with true <- is_binary(id), {:ok, %{} = actor} <- Actor.lookup(%{"id" => id}) do
      {:ok, if(AdminSite.master?(actor), do: AdminSite.acting(actor, site_id), else: actor)}
    else
      _gone -> :error
    end
  end

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()
end
