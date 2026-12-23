# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.Tried do
  @moduledoc """
  A call a person tried on a page that asks first, from the card to its answer: what the two Try
  its share (`MishkaAutomationWeb.Hub.Tryout` on the hub, `MishkaAutomationWeb.Hub.ToolTry` on a
  changing tool's page).

    * the card keeps which page it was tried on (`tried_on` of `MishkaAutomation.Hub.Call.run/4`),
      and once it is approved Decisions links the person who tried it there (`answer_path/2`);
    * the page follows the site's cards. When the one it waits for changes, or when the card's
      link opens it (`?card=<id>`), the component asks the door how the call stands
      (`answer/3`): approved, it runs now, once, as it does when an agent looks again, and the
      answer is drawn in the box.
  """

  alias MishkaAutomation.Hub.{Call, Caller}
  alias MishkaAutomation.Wait
  alias MishkaAutomationWeb.Routes
  alias Phoenix.Socket.Broadcast

  @doc "The id of the card `message` says changed, or nil for any other message."
  @spec card_of(term()) :: String.t() | nil
  def card_of(%Broadcast{payload: %{data: %Wait{id: id}}}), do: id
  def card_of(_message), do: nil

  @doc "Asks `component` (its module and id) how the card `card_id` stands; it looks only when it waits for it."
  @spec changed({module(), String.t()}, String.t()) :: :ok
  def changed({module, id}, card_id) do
    Phoenix.LiveView.send_update(module, id: id, card_changed: card_id)
    :ok
  end

  @doc "How the tried call of the card `card_id` stands for `caller`, as `shown` draws an answer."
  @spec answer(Caller.t(), String.t(), (Call.answer() | {:done, atom()} -> map())) :: map()
  def answer(%Caller{} = caller, card_id, shown),
    do: caller |> Call.card_status(card_id) |> shown.()

  @doc """
  The page that shows the answer of the approved MCP hub `card` to `me`, the person who tried it;
  nil for a card an agent opened, one another person tried and one that was not approved.
  """
  @spec answer_path(map(), String.t()) :: String.t() | nil
  def answer_path(
        %{
          purpose: :hub,
          state: :answered,
          answer_kind: :approved,
          id: id,
          decision: %{"tried_on" => page, "acts_as" => me, "tool" => tool}
        } = card,
        me
      ),
      do: path(page, tool, id, card.site_id)

  def answer_path(_card, _me), do: nil

  defp path("hub", tool, id, _site_id), do: Routes.hub_path(try: tool, card: id)
  defp path("tool", tool, id, site_id), do: Routes.tried_tool_path(tool, id, site_id)
  defp path(_agent, _tool, _id, _site_id), do: nil
end
