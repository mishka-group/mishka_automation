# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.BuilderAgentCards do
  @moduledoc """
  The decision cards an editor's Assistant tab answers in place (ADR 0031, amendment "The builder
  connects an agent in a dialog"): on the builder's `"builder:agent:cards"` event, the waiting MCP
  hub cards of agents' calls on the open document that the person on the page may answer, read
  with `MishkaAutomation.Wait :document_cards` as that person (the Decisions deck's own rule,
  `MishkaAutomation.Resources.Preparations.MayAnswer`), and the reasons a refusal may give.

  The payload is `%{section:, resource_id:, site_id:, actor:, message:, cards: [], reasons: []}`.
  `message` is nil on the first read, or the notification of a broadcast on the guide's `cards`
  topics (`MishkaAutomation.Hooks.BuilderAgentConnect`): one that is not about an MCP hub card
  answers `cards: :unchanged` with no query, so a site whose workflows wait on timers costs an
  open editor nothing. Else one read, and one more of the people the cards act as when any card
  acts as someone else.

  A card is `%{id, title, said, who, agent, tool, body, asked_at, ends_at, open, locked}`: `said`
  the plain sentence it opens with on this record and `who` the line of who asks
  (`MishkaAutomation.Hub.Asked`), `body` the call's arguments and the lines its agent added since
  (`MishkaAutomation.Hub.AskedCard`), `open` `%{href, label}` its own view on the Decisions page, and
  `locked` nil, or the sentence that says the person may only read it: its call acts as someone
  with more rights, such as a master
  (`MishkaAutomation.Resources.Validations.MayAnswer.locks/2`); such a card is drawn with that
  line and no answer, says none of its record's words
  (`MishkaAutomation.Resources.Preparations.Veiled`), and its answer is refused with it. A reason is `%{key, label}`.
  `MishkaAutomation.Hooks.BuilderAgentAnswer` answers them.
  """
  use MishkaInstaller.Event.Hook, event: "builder:agent:cards", initial: %{priority: 50}

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Decisions.Card
  alias MishkaAutomation.Hub.Asked
  alias MishkaAutomation.Resources.Validations.MayAnswer
  alias MishkaAutomation.Wait
  alias MishkaAutomationWeb.Decisions.Parts
  alias MishkaAutomationWeb.Routes

  require Ash.Query

  @impl true
  def call(%{cards: [], resource_id: id, site_id: site_id, actor: actor} = payload)
      when is_binary(id) and is_binary(site_id) and is_map(actor) do
    new_payload =
      payload
      |> Map.put(:cards, cards(payload[:message], id, site_id, actor))
      |> Map.put(:reasons, reasons())

    {:reply, new_payload}
  end

  def call(payload), do: {:reply, payload}

  @doc """
  The cards of the document `id` on `site_id` that `actor` may answer, or `:unchanged` when
  `message` is a notification about anything but an MCP hub card.
  """
  @spec cards(term(), String.t(), String.t(), map()) :: [map()] | :unchanged
  def cards(%{data: %Wait{purpose: :hub}}, id, site_id, actor), do: cards(nil, id, site_id, actor)
  def cards(%{data: _other}, _id, _site_id, _actor), do: :unchanged

  def cards(_first, id, site_id, actor) do
    Wait
    |> Ash.Query.for_read(:document_cards, %{document_id: id}, actor: actor, tenant: site_id)
    |> Ash.read()
    |> case do
      {:ok, waits} -> shown(waits, actor)
      {:error, _refused} -> []
    end
  end

  @doc """
  Reads one card `card_id` of the document `document_id` that `actor` may answer, as `cards/4`
  does.
  """
  @spec card(String.t(), String.t(), String.t(), map()) :: {:ok, Wait.t()} | :error
  def card(card_id, document_id, site_id, actor) do
    Wait
    |> Ash.Query.for_read(:document_cards, %{document_id: document_id},
      actor: actor,
      tenant: site_id
    )
    |> Ash.Query.filter(id == ^card_id)
    |> Ash.read_one()
    |> case do
      {:ok, %Wait{} = wait} -> {:ok, wait}
      _gone -> :error
    end
  end

  @doc "The kinds of reason a refusal gives, as the Decisions page names them."
  @spec reasons() :: [map()]
  def reasons, do: for({key, label, _sentence} <- Parts.reasons(), do: %{key: key, label: label})

  defp shown(waits, actor) do
    locks = MayAnswer.locks(waits, actor)
    Enum.map(waits, &row(&1, locks))
  end

  defp row(%Wait{decision: decision} = wait, locks) do
    decision = decision || %{}

    %{
      id: wait.id,
      title: wait.title || decision["title"],
      said: Asked.here(decision),
      who: Asked.who(decision),
      agent: decision["agent"],
      tool: decision["tool"],
      body: Card.veiled_text(wait) || body(wait),
      asked_at: wait.inserted_at,
      ends_at: wait.until,
      open: %{href: Routes.decisions_path(wait.id), label: gettext("Open in Decisions")},
      locked: Map.get(locks, wait.id)
    }
  end

  # What stands in the place of the words of a card the person may only know of
  # (`Card.veiled_text/1`), else what changed since it was asked, the call's own arguments, then what
  # its agent added while the card waits.
  defp body(%{decision: decision} = wait) do
    said =
      for line <- Card.added_lines(decision),
          do: gettext("{$agent} added: {$line}", agent: line.by, line: line.text)

    [Card.since(wait), (decision || %{})["body"] | said]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join("\n")
  end
end
