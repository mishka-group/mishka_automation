# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.KnowledgeReferenceSystem do
  @moduledoc """
  A memory system that is not Postgres (`MishkaAutomation.Knowledge.System`, key
  `test.reference`), kept in an ETS table in this node's memory, as an outside store would keep
  them in its own service: proof that a store a plugin adds passes everything the built-in one
  does (`MishkaAutomation.Test.KnowledgeSystemCase`).

  It ranks by words: a piece scores one for each of the question's words (three letters or
  more) or phrases its title, heading path or text holds, and only a piece that scores is
  answered. **It applies the reader's filter before it ranks** (`Filter.match?/2`), as the
  contract asks, so a strict reader gets its own best pieces.

  `start/0` makes the table, once, from `test_helper.exs`; the rows of one site are kept by
  `{site_id, item_id}`, so async tests of other sites never meet.
  """

  use MishkaAutomation.Knowledge.System,
    key: "test.reference",
    label: "Reference store",
    store: "this node's memory",
    summary: "Keeps pieces in this node's memory, for the tests."

  alias MishkaAutomation.Knowledge.System.Filter

  @table __MODULE__

  @doc "Makes the table the system keeps its pieces in, once; owned by the calling process."
  @spec start() :: :ok
  def start do
    if :ets.whereis(@table) == :undefined,
      do: :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])

    :ok
  end

  @impl true
  def keep(pieces, %{site_id: site_id, item_id: item_id}) do
    old = item_pieces(site_id, item_id)
    by_hash = Map.new(old, &{&1.hash, &1})
    new_hashes = MapSet.new(pieces, & &1.hash)

    kept =
      Enum.map(pieces, fn piece ->
        Map.put(
          piece,
          :id,
          (by_hash[piece.hash] && by_hash[piece.hash].id) || Ecto.UUID.generate()
        )
      end)

    :ets.insert(@table, {{site_id, item_id}, kept})

    {:ok,
     %{
       written: Enum.count(pieces, &(not Map.has_key?(by_hash, &1.hash))),
       kept: Enum.count(pieces, &Map.has_key?(by_hash, &1.hash)),
       dropped: Enum.count(old, &(not MapSet.member?(new_hashes, &1.hash)))
     }}
  end

  @impl true
  def search(%{question: question, filter: %Filter{} = filter, limit: limit}, %{site_id: site_id}) do
    words = Enum.filter(question.terms, &(String.length(&1) >= 3))
    phrases = Enum.map(question.phrases, &Enum.join(&1, " "))

    pieces =
      @table
      |> :ets.match_object({{site_id, :_}, :_})
      |> Enum.flat_map(&elem(&1, 1))
      |> Enum.filter(&Filter.match?(filter, &1))
      |> Enum.map(&{&1, score(&1, words, phrases)})
      |> Enum.filter(fn {_piece, score} -> score > 0 end)
      |> Enum.sort_by(fn {piece, score} -> {-score, piece.id} end)
      |> Enum.take(limit)
      |> Enum.map(&elem(&1, 0))

    {:ok, pieces}
  end

  defp score(piece, words, phrases) do
    text =
      [piece.title || "" | piece.heading_path || []]
      |> Kernel.++([piece.text])
      |> Enum.join(" ")
      |> String.downcase()

    Enum.count(words ++ phrases, &String.contains?(text, &1))
  end

  @impl true
  def read(item_ids, %{site_id: site_id}),
    do:
      {:ok,
       Enum.flat_map(
         item_ids,
         &(site_id |> item_pieces(&1) |> Enum.sort_by(fn piece -> piece.place end))
       )}

  @impl true
  def forget(item_ids, %{site_id: site_id}) do
    Enum.each(item_ids, &:ets.delete(@table, {site_id, &1}))
    :ok
  end

  defp item_pieces(site_id, item_id) do
    case :ets.lookup(@table, {site_id, item_id}) do
      [{_key, pieces}] -> pieces
      [] -> []
    end
  end
end
