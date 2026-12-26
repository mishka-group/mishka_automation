# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.ShareCard do
  @moduledoc """
  The decision card of a share request (#235): a `MishkaAutomation.Wait` of purpose `:share`, of
  the card class `share` (`MishkaAutomation.CardClass.Share`), with no run, in Decisions with
  every other card. Answering it decides the request
  (`MishkaAutomation.Resources.Changes.ShareAnswered`); the Knowledge page's Approve and Keep
  narrow answer it too, so there is one way to decide.

  It asks the person picked to decide (`user:<id>`), else whoever may share notes on the site
  (`permission:admin:dashboard:automation:knowledge:share`); a master and a holder of all of
  Automation read every card of the site (`MishkaAutomation.Decisions.Audience`). It never ends
  by itself: shared memory waits for a person.

  Its `decision` carries the request (`request_id`), the note (`note_id`), the place asked
  (`to`) and the note's page (`link`), which the Decisions page opens. The note's text is not in it:
  the page reads it as the person who looks (`with_note/2`), so the card shows the note as it is now,
  and nobody reads there what they may not read in Knowledge.
  """

  import MishkaCmsCore.Localized, only: [plain: 3]
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Decisions.Settings, as: Cards
  alias MishkaAutomation.Knowledge.{NoteScope, Share}
  alias MishkaAutomation.KnowledgeNote
  alias MishkaAutomation.Resources.Changes.Helpers
  alias MishkaAutomation.Tools.Handed

  @share "permission:admin:dashboard:automation:knowledge:share"

  @doc "Opens the card of the request `request` (its id given) about `note`; answers the card."
  @spec open(map(), map()) :: {:ok, MishkaAutomation.Wait.t()} | {:error, term()}
  def open(request, note) do
    now = DateTime.utc_now()
    asked = asked(request)
    place = place(request.to_scope)
    title = note.title |> then(&plain("default", gettext_noop("Share \"{$title}\""), title: &1))

    decision = %{
      "kind" => "approval",
      "prompt" =>
        plain("default", gettext_noop("May \"{$title}\" be shared with {$place}?"),
          title: note.title,
          place: place
        ),
      "title" => String.slice(title, 0, 160),
      "subject" =>
        plain("default", gettext_noop("\"{$title}\" asks to be shared with {$place}."),
          title: note.title,
          place: place
        ),
      "body" => request.why || "",
      "chips" => [plain("default", gettext_noop("Knowledge"), [])],
      "next" => [],
      "back_to" => [],
      "may_send_back" => false,
      "why" =>
        plain(
          "default",
          gettext_noop(
            "Shared memory changes what other runs read, so a person approves it and picks how far it reaches."
          ),
          []
        ),
      "card_class" => "share",
      "answered_by" => asked,
      "request_id" => request.id,
      "note_id" => note.id,
      "to" => Atom.to_string(request.to_scope),
      "link" => MishkaAutomationWeb.Routes.knowledge_note_path(note.id, "sharing")
    }

    MishkaAutomation.Wait
    |> Ash.Changeset.for_create(
      :open_share,
      %{
        decision: decision,
        title: decision["title"],
        asked: asked,
        remind_at: Helpers.remind_at(now, Cards.get(note.site_id))
      },
      tenant: note.site_id,
      authorize?: false
    )
    |> Ash.create()
  end

  @doc """
  The open share `card` with the note it asks about on it, as `actor` may read it: its memory, who will
  find it and its text, a secret hidden (`MishkaAutomation.Tools.Handed`), or a line that says they may
  not read it. Any other card as it is. One query, with the memory and the text of now.
  """
  @spec with_note(map() | nil, map()) :: map() | nil
  def with_note(
        %{purpose: :share, state: :open, decision: %{"note_id" => id} = decision} = card,
        actor
      ) do
    look = id |> note(actor: actor, tenant: card.site_id) |> look(decision["to"])
    %{card | decision: Map.put(decision, "look", Map.put(look, "on_card", true))}
  end

  def with_note(card, _actor), do: card

  defp note(id, opts) do
    KnowledgeNote
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select([:id, :title])
    |> Ash.Query.load(memory: [:name], current_version: [:text])
    |> Ash.read_one(opts)
  end

  defp look({:ok, %{current_version: %{text: text}} = note}, to) do
    [
      {gettext("Text"), text},
      {gettext("Memory"), memory(note.memory)},
      {gettext("Who will find it"), to |> reach() |> place()}
    ]
    |> Enum.reject(fn {_name, value} -> value in [nil, ""] end)
    |> Handed.listed(gettext("Show all"))
    |> Map.put("title", gettext("The note as it is now"))
  end

  defp look(_not_theirs, _to),
    do: %{
      "label" => gettext("Show all"),
      "rows" => [],
      "title" =>
        gettext("You may not read this note, or it is gone, so its text is not shown here.")
    }

  defp memory(%{name: name}), do: name
  defp memory(_not_theirs), do: nil

  defp reach(to), do: Enum.find(NoteScope.scopes(), &(Atom.to_string(&1) == to))

  @doc "Closes the card `card_id` of `site_id` that waits, with nothing answered: its request left."
  @spec close(String.t() | nil, String.t()) :: :ok
  def close(nil, _site_id), do: :ok

  def close(card_id, site_id) do
    MishkaAutomation.Wait
    |> Ash.get(card_id, tenant: site_id, authorize?: false)
    |> case do
      {:ok, %{state: :open} = card} ->
        card
        |> Ash.Changeset.for_update(:close, %{}, tenant: site_id, authorize?: false)
        |> Ash.update!()

        :ok

      _gone ->
        :ok
    end
  end

  @doc """
  Opens the answered card `card_id` of `site_id` again, after Undo took its answer back: the same
  card waits in Decisions, with no answer on it, so it is no longer listed as answered (a level
  card's Undo does the same). Answers `:error` when the card is not there or not answered.
  """
  @spec reopen(String.t() | nil, String.t()) :: {:ok, MishkaAutomation.Wait.t()} | :error
  def reopen(nil, _site_id), do: :error

  def reopen(card_id, site_id) do
    with {:ok, %{state: :answered} = card} <-
           Ash.get(MishkaAutomation.Wait, card_id, tenant: site_id, authorize?: false),
         {:ok, card} <-
           card
           |> Ash.Changeset.for_update(
             :reopen_share,
             %{remind_at: Helpers.remind_at(DateTime.utc_now(), Cards.get(site_id))},
             tenant: site_id,
             authorize?: false
           )
           |> Ash.update() do
      {:ok, card}
    else
      _not_answered -> :error
    end
  end

  defp asked(%{decider_id: id}) when is_binary(id), do: ["user:" <> id]
  defp asked(_request), do: [@share]

  defp place(scope), do: Share.shared_with(scope)
end
