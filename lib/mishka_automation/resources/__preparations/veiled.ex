# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.Veiled do
  @moduledoc """
  A card says to each reader what they may open: the one place, on every read of a
  `MishkaAutomation.Wait` that carries a reader, whichever page, tool or relationship reads it.

  The words of an MCP hub card (`purpose: :hub`) are those of the record its call is about, written
  as the person it acts as reads it. Someone its `hub_lock` calculation lets answer it
  (`MishkaAutomation.Decisions.Audience.hub_lock/1`) could open that record themselves, and reads
  the whole card, its title with the agent's name as cards say it now
  (`MishkaAutomation.Hub.Asked.titled/2`). Anyone else who reads the card, open or ended, learns that an agent's card waits,
  for whom, with which tool and who answers it:

    * `title` is the sentence with no record and no agent's name in it
      (`MishkaAutomation.Hub.Asked.title_for_anyone/1`);
    * `decision` keeps only what is no record's (`kept/0`), the kind of record among them, and says
      `"veiled" => true`, which the pages draw as
      `MishkaAutomation.Decisions.Card.veiled_text/1`;
    * `answer` keeps the answer without its words, `then_text` what follows such an answer, and
      `given_note` is left out.

  A card about something only the person it acts as may read, such as a note in their own notebook
  (`MishkaAutomation.Knowledge.OwnCall`), is read whole by that person alone.

  A card that asks to share a note (`purpose: :share`) is read whole by the people who decide it
  while it waits, and by the note's owner. For anyone else, and for the deciders once it was
  answered or closed, unless they may read the note itself, its title is "A note asks to be shared
  with everyone on this site" (`MishkaAutomation.Knowledge.ShareCard.title_for_anyone/1`) and its `decision`
  keeps the place it asks for, who answers it and nothing of the note.

  Any other card is as it is: a run's card shows its run, to whom its project lets read that run
  (ADR 0045). Only a write an approval's card lists for the steps after it is named and no more, for
  every reader: a page asks what of it the reader may read for the one card it shows
  (`MishkaAutomation.Engine.CoveredWrites.as_read_by/2`).

  A read that filters or sorts by one of these fields finds only the cards the reader reads whole,
  so what it finds, or how many, says nothing of the others.

  The reader is the read's actor, or the `:card_reader` of its context where a page reads as
  someone else, or as nobody, for the person who looks (`for_reader/2`). A read with neither is the
  engine's, and is untouched; so are the actions named in `except`, which only the engine runs, for
  whoever started the run, or which read no such card. The lock is a calculation of the same query: no query more.
  """

  use Ash.Resource.Preparation

  require Ash.Query

  alias MishkaAutomation.Decisions.{Audience, Card}
  alias MishkaAutomation.Engine.CoveredWrites
  alias MishkaAutomation.Hub.Asked
  alias MishkaAutomation.Resources.Changes.KeepAnswer

  @words [:title, :decision, :answer, :then_text, :given_note]

  @kept ~w(kind card_class prompt tool subject agent app via chips acts_as answered_by expires_at
    next back_to may_send_back tried_on window_closed gone drawn own own_of)

  # The question and the subject of a share card hold the title of its note.
  @kept_of_share (@kept -- ~w(prompt subject)) ++ ~w(to why)

  @doc "The fields that hold a card's words."
  @spec words() :: [atom()]
  def words, do: @words

  @doc "What a card's `decision` keeps for a reader who may not open its record, by its purpose."
  @spec kept(atom()) :: [String.t()]
  def kept(:share), do: @kept_of_share
  def kept(_hub), do: @kept

  @doc "`query` for the person who looks at what it reads, whoever its actor is."
  @spec for_reader(Ash.Query.t() | module(), map()) :: Ash.Query.t()
  def for_reader(query, %{id: _id} = reader),
    do: Ash.Query.set_context(query, %{card_reader: reader})

  @doc """
  `card`, read by the engine, as whoever may not open its record reads it: an MCP hub card without its
  record's words, one that asks to share a note without the note's, any other as it is. For what tells of a
  card outside its reads, such as a chat.
  """
  @spec for_anyone(MishkaAutomation.Wait.t()) :: MishkaAutomation.Wait.t()
  def for_anyone(%{purpose: purpose} = card) when purpose in [:hub, :share], do: cut_card(card)
  def for_anyone(card), do: card

  @impl true
  def prepare(%{action: %{name: action}} = query, opts, context) do
    reader = query.context[:card_reader] || context.actor

    case {action in Keyword.get(opts, :except, []), reader} do
      {false, %{id: id, site_id: _site}} when is_binary(id) ->
        args = Audience.args(reader)
        query |> found_whole(args) |> as_read_by(args)

      _the_engine ->
        query
    end
  end

  # What a filter or a sort by a card's words finds tells those words.
  defp found_whole(query, %{person_id: id, person_site_id: site_id}) do
    case Enum.any?(asked_of(query), &(&1 in @words)) do
      true ->
        Ash.Query.filter(query, hub_lock(person_id: ^id, person_site_id: ^site_id) == :none)

      false ->
        query
    end
  end

  defp asked_of(%{filter: filter, sort: sort}) do
    filtered = for %{relationship_path: [], attribute: field} <- refs(filter), do: name(field)
    sorted = for {field, _direction} <- sort || [], do: name(field)
    filtered ++ sorted
  end

  defp refs(nil), do: []
  defp refs(filter), do: Ash.Filter.list_refs(filter)

  defp name(%{name: name}), do: name
  defp name(name), do: name

  defp as_read_by(%{select: [_ | _] = select} = query, args) do
    case Enum.any?(select, &(&1 in @words)) do
      true -> query |> Ash.Query.ensure_selected([:decision, :purpose]) |> veiling(args)
      false -> query
    end
  end

  defp as_read_by(query, args), do: veiling(query, args)

  defp veiling(query, args) do
    query
    |> Ash.Query.load(hub_lock: args)
    |> Ash.Query.after_action(fn _query, cards -> {:ok, Enum.map(cards, &veiled/1)} end)
  end

  defp veiled(
         %{hub_lock: :none, purpose: :hub, title: "" <> title, decision: %{} = asked} = card
       ),
       do: %{card | title: Asked.titled(title, asked)}

  defp veiled(%{hub_lock: :none, decision: %{"lets" => _writes} = decision} = card),
    do: %{card | decision: CoveredWrites.cut(decision)}

  defp veiled(%{hub_lock: :none} = card), do: card
  defp veiled(card), do: cut_card(card)

  defp cut_card(card), do: Enum.reduce(@words, card, &said(&2, &1, Map.fetch!(&2, &1)))

  # The decision comes after the title, which is made of it.
  defp said(card, _field, value) when is_nil(value) or is_struct(value, Ash.NotLoaded), do: card

  defp said(card, :title, _title), do: %{card | title: Card.title_for_anyone(card)}
  defp said(card, :decision, decision), do: %{card | decision: cut(card, decision)}
  defp said(card, :answer, answer), do: %{card | answer: Map.take(answer, ["answer"])}
  defp said(card, :given_note, _note), do: %{card | given_note: nil}

  defp said(card, :then_text, _text),
    do: %{card | then_text: KeepAnswer.then_line(card, card.answer_kind)}

  defp cut(%{purpose: purpose} = card, decision) do
    decision
    |> Map.take(kept(purpose))
    |> Map.merge(%{"veiled" => true, "title" => Card.title_for_anyone(card)})
    |> about(purpose, decision["about"])
    |> taken_back(decision["taken_back"])
  end

  defp about(cut, :share, _no_record), do: cut
  defp about(cut, _hub, record), do: Map.put(cut, "about", Asked.kind_only(record))

  defp taken_back(cut, %{} = back), do: Map.put(cut, "taken_back", Map.take(back, ["by"]))
  defp taken_back(cut, _not_taken_back), do: cut
end
