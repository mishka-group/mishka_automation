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
  the page reads it for the person who looks (`with_note/2`), so the card shows the note as it is now.

  ## Who reads the note there

  Asking to share a note lets the people who decide read it on its card, until they have decided:
  its title and its text, only there and only while the card waits, whatever they may read in
  Knowledge. Any other reader is told that a note asks to be shared and where to
  (`title_for_anyone/1`). `MishkaAutomation.Decisions.Audience.hub_lock/1` is that rule, and every read of
  a card asks it (`MishkaAutomation.Resources.Preparations.Veiled`).
  """

  import MishkaCmsCore.Localized, only: [plain: 3]
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Decisions.Audience
  alias MishkaAutomation.Decisions.Settings, as: Cards
  alias MishkaAutomation.Knowledge.{NoteScope, Share}
  alias MishkaAutomation.{KnowledgeNote, Wait}
  alias MishkaAutomation.Resources.Changes.Helpers
  alias MishkaAutomation.Tools.Handed

  @share "permission:admin:dashboard:automation:knowledge:share"

  @doc "Opens the card of the request `request` (its id given) about `note`; answers the card."
  @spec open(map(), map()) :: {:ok, MishkaAutomation.Wait.t()} | {:error, term()}
  def open(request, note) do
    now = DateTime.utc_now()
    asked = asked(request)
    shared = Share.shared(request.to_scope)

    decision = %{
      "kind" => "approval",
      "prompt" =>
        plain("default", gettext_noop("May \"{$title}\" be {$shared}?"),
          title: note.title,
          shared: shared
        ),
      "title" => request.to_scope |> title(note.title) |> String.slice(0, 160),
      "subject" =>
        plain("default", gettext_noop("\"{$title}\" asks to be {$shared}."),
          title: note.title,
          shared: shared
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
  The title of a share card for whoever may not read its note, from the card's `decision`: "A note
  asks to be shared with everyone on this site".
  """
  @spec title_for_anyone(map() | nil) :: String.t()
  def title_for_anyone(%{"to" => to}) when is_binary(to) do
    plain("default", gettext_noop("A note asks to be {$shared}"),
      shared: to |> reach() |> Share.shared()
    )
  end

  def title_for_anyone(_decision),
    do: plain("default", gettext_noop("A note asks to be shared"), [])

  @doc "The title of a share card whose note's owner has not asked, for anybody else: it asks nothing of them."
  @spec title_of_unasked() :: String.t()
  def title_of_unasked,
    do: plain("default", gettext_noop("A note its owner has not asked to share"), [])

  defp title(:personal, title),
    do: plain("default", gettext_noop("Keep \"{$title}\""), title: title)

  defp title(_wider, title),
    do: plain("default", gettext_noop("Share \"{$title}\""), title: title)

  @doc """
  The open share `card` with the note it asks about on it, for `actor`, who reads the card whole: its
  text, who will find it and its memory, a secret hidden (`MishkaAutomation.Tools.Handed`). The note is
  read because the card lets them, whatever they may read in Knowledge, in one query that asks the
  card's own rule once more, so a request taken back this moment shows nothing. A note that is one
  person's own has no link for anybody else, since its page opens for its owner alone. A card they read
  veiled, and any other card, as it is.
  """
  @spec with_note(map() | nil, map()) :: map() | nil
  def with_note(%{decision: %{"veiled" => true}} = card, _actor), do: card

  def with_note(
        %{purpose: :share, state: :open, decision: %{"note_id" => id} = decision} = card,
        actor
      ) do
    note = note(id, card, actor)
    look = Map.put(look(note, decision["to"]), "on_card", true)

    %{card | decision: decision |> Map.put("look", look) |> linked(note, actor)}
  end

  def with_note(card, _actor), do: card

  defp note(id, %{id: card_id, site_id: site_id}, actor) do
    %{person_id: person_id, person_site_id: person_site_id} = Audience.args(actor)
    lock = person_id |> Audience.person(person_site_id) |> Audience.hub_lock()

    KnowledgeNote
    |> Ash.Query.filter(
      id == ^id and exists(Wait, id == ^card_id and state == :open and ^lock == :none)
    )
    |> Ash.Query.select([:id, :title, :scope, :owner_id])
    |> Ash.Query.load(memory: [:name], current_version: [:text])
    |> Ash.read_one(tenant: site_id, authorize?: false)
  end

  defp linked(decision, {:ok, %{scope: :personal, owner_id: owner}}, %{id: id}) when owner != id,
    do: Map.delete(decision, "link")

  defp linked(decision, _note, _actor), do: decision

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

  defp look(_gone, _to),
    do: %{
      "label" => gettext("Show all"),
      "rows" => [],
      "title" => gettext("The note can no longer be read here.")
    }

  defp memory(%{name: name}), do: name
  defp memory(_none), do: nil

  defp reach(to), do: Enum.find(NoteScope.scopes(), &(Atom.to_string(&1) == to))

  @doc """
  Whether somebody may answer the card `wait` now: false for a share card whose note is gone, or is
  one person's own and they have not asked to share it, so nobody is reminded of it. One query for a
  share card, none for any other.
  """
  @spec answerable?(map()) :: boolean()
  def answerable?(%{purpose: :share, id: id, site_id: site_id}) do
    Wait
    |> Ash.Query.filter(id == ^id and ^Audience.share_readable())
    |> Ash.exists?(tenant: site_id, authorize?: false)
  end

  def answerable?(_wait), do: true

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
