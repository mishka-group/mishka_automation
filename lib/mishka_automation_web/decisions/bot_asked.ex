# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Decisions.BotAsked do
  @moduledoc """
  What a bot was asked, on the card its wake waits for: "Lena Fischer" and their words, so whoever says yes
  knows to what.

  The words are the run's (`MishkaAutomation.Bots.Wakes`) and are read as the person who looks, so a reader who may
  not open the run sees none. No card keeps a copy: somebody in a chat who asks to be forgotten
  (`MishkaAutomation.Bots.Forget`) is gone here as well.
  """
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Run

  @doc "`card` with what its bot was asked, for the one card that is open: one read, only for a card of a bot's run."
  @spec told(map() | nil, map()) :: map() | nil
  def told(%{run_of_bot: true, decision: decision, run_id: id, site_id: site_id} = card, user)
      when not is_map_key(decision, "veiled") do
    Run
    |> Ash.Query.for_read(:read_any, %{}, actor: user, tenant: site_id)
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select([:input])
    |> Ash.read_one()
    |> case do
      {:ok, %{input: %{"text" => "" <> text, "from" => "" <> from}}} when text != "" ->
        Ash.Resource.put_metadata(card, :bot_asked, %{from: from, text: text})

      _not_theirs ->
        card
    end
  end

  def told(card, _user), do: card

  attr(:card, :map, required: true)
  attr(:class, :any, default: nil)

  def words(assigns) do
    assigns = assign(assigns, :asked, Ash.Resource.get_metadata(assigns.card, :bot_asked))

    ~H"""
    <div :if={@asked} class={@class} data-testid="card-bot-asked">
      <div class="text-[10.5px] font-bold text-[#6f6d68]">{gettext("What it was asked")}</div>
      <div class="mt-2 border-s-2 border-[#dcdbf5] ps-3 [overflow-wrap:anywhere]">
        <div class="text-[11px] font-bold text-[#6f6d68]">{@asked.from}</div>
        <div
          class="max-h-[220px] overflow-y-auto whitespace-pre-line text-[12.5px] font-medium leading-[1.6] text-[#3a382f]"
          dir="auto"
          phx-no-format
        >{@asked.text}</div>
      </div>
    </div>
    """
  end
end
