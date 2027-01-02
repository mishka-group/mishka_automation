# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Alike do
  @moduledoc """
  Whether a captured note says nearly what a note its person may read says already, such as an
  older version of the same page. The capture says so before it asks where the note belongs, and
  the person keeps both, puts the new text in the other note
  (`MishkaAutomation.Knowledge.Capture.replace/2`) or skips it: it is never decided for them.

  The notes to compare with are the ones the words of its title and first lines find, by the
  person's own search (`MishkaAutomation.Knowledge.Search`), so a memory they may not read is never
  named. Two reads beside that search at most, and no model.
  """

  require Ash.Query

  alias MishkaAutomation.Knowledge.{Cleaner, Parser, Reader, Search}
  alias MishkaAutomation.KnowledgeNote

  @alike 0.7
  @compared 5
  @row 4

  @typedoc "The note it looks like, as a capture's step keeps it: how much of the two is the same, in percent."
  @type t :: %{String.t() => String.t() | pos_integer()}

  @doc "The note most like `note`, whose Markdown is `text`, among the ones `actor` may read, or nil."
  @spec of(KnowledgeNote.t(), String.t(), map()) :: t() | nil
  def of(note, text, actor) do
    words = words(text)

    with {:ok, reader} <- Reader.new(actor, site_id: note.site_id),
         {:ok, %{hits: [_one | _more] = hits}} <-
           Search.outcome(String.slice("#{note.title} #{words}", 0, 400), reader,
             limit: @compared,
             arms: ["words"],
             without: [note.id],
             log: false,
             rerank: false
           ) do
      hits
      |> Enum.flat_map(&[&1.note_id | Enum.map(&1.also, fn also -> also.note_id end)])
      |> Enum.filter(& &1)
      |> others(note.site_id, actor)
      |> most(words)
    else
      _none_found_or_refused -> nil
    end
  end

  @doc """
  How much of two texts is the same, 0.0 to 1.0: the share of their rows of #{@row} words that stand in
  both.

      iex> MishkaAutomation.Knowledge.Alike.same("Refunds take 14 days.", "Refunds take 14 days")
      1.0
      iex> MishkaAutomation.Knowledge.Alike.same("Refunds take 14 days", "Parcels leave the house at nine")
      0.0
  """
  @spec same(String.t(), String.t()) :: float()
  def same(one, other) do
    {one, other} = {rows(one), rows(other)}
    both = one |> MapSet.intersection(other) |> MapSet.size()
    both / max(MapSet.size(one) + MapSet.size(other) - both, 1)
  end

  defp rows(text) do
    words = ~r/[\p{L}\p{N}]+/u |> Regex.scan(String.downcase(text)) |> List.flatten()

    case Enum.chunk_every(words, @row, 1, :discard) do
      [] -> MapSet.new([words])
      rows -> MapSet.new(rows)
    end
  end

  defp words(text) do
    case Parser.parse(Parser.Markdown, text) do
      {:ok, %{blocks: blocks}} -> Enum.map_join(blocks, " ", &Cleaner.words/1)
      {:error, _not_read} -> ""
    end
  end

  defp others([], _site_id, _actor), do: []

  defp others(ids, site_id, actor) do
    KnowledgeNote
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.load(current_version: [:text])
    |> Ash.read!(actor: actor, tenant: site_id, page: false)
    |> Enum.filter(& &1.current_version)
  end

  defp most(notes, words) do
    notes
    |> Enum.map(&{&1, same(words, words(&1.current_version.text))})
    |> Enum.filter(fn {_note, same} -> same >= @alike end)
    |> Enum.max_by(&elem(&1, 1), fn -> nil end)
    |> case do
      nil ->
        nil

      {%{id: id, title: title}, same} ->
        %{"note_id" => id, "title" => title, "same" => floor(same * 100)}
    end
  end
end
