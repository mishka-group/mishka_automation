# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.Tried do
  @moduledoc """
  A call a person tried on a page that asks first, from the card to its answer: what the two Try
  its share (`MishkaAutomationWeb.Hub.Tryout` on the hub, `MishkaAutomationWeb.Hub.ToolTry` on a
  changing tool's page).

    * the page keeps what its result box shows with `put/3`. While that is a call that waits for a
      person, the box waits for its card, which lives as long as the box does
      (`MishkaAutomation.Hub.TriedCard`): its link opens in a new tab, so the box stays;
    * the page follows the site's cards. When the one it waits for changes, the component asks the
      door how the call stands (`answered/3`): approved, it runs now, once, and the answer is drawn
      in the box.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Hub.{Archived, Call, Caller, Error, Tool, TriedCard}
  alias MishkaAutomation.Wait
  alias MishkaAutomationWeb.Control.SitePick
  alias MishkaAutomationWeb.Routes
  alias Phoenix.LiveView.Socket
  alias Phoenix.Socket.Broadcast

  @archived gettext_noop(
              "This record is archived, so the tool does not reach it. Restore it first, then try again."
            )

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

  @doc """
  Shows `result` (nil for nothing) in the box of a call on the site `site_id`. The card of the
  call it showed before ends when the box no longer waits for it.
  """
  @spec put(Socket.t(), map() | nil, String.t() | nil) :: Socket.t()
  def put(%{assigns: %{result: %{card: card}}} = socket, %{card: card} = result, _site_id),
    do: assign(socket, :result, result)

  def put(%{assigns: assigns} = socket, result, site_id) do
    if beside = assigns[:beside], do: TriedCard.left(beside)
    beside = result && result[:card] && TriedCard.watch(result.card, site_id)
    assign(socket, result: result, beside: beside)
  end

  @doc "Asks the door, as `caller`, how the call the box waits for stands, and shows it."
  @spec answered(Socket.t(), Caller.t(), (Call.answer() | {:done, atom()} -> map())) :: Socket.t()
  def answered(%{assigns: %{result: %{card: card_id}} = assigns} = socket, caller, shown) do
    case caller |> Call.card_status(card_id) |> shown.() do
      %{card: ^card_id} = waits ->
        assign(socket, :result, waits)

      settled ->
        TriedCard.settled(assigns.beside)
        assign(socket, result: settled, beside: nil)
    end
  end

  @doc """
  `answer` of a call of `tool` with `args`, or of its dry run. When the record it names was not
  found and is one the person archived or may see in the archive, it says that
  (`MishkaAutomation.Hub.Archived`).
  """
  @spec told(tuple(), Caller.t(), Tool.t() | nil, map()) :: tuple()
  def told(answer, %Caller{} = caller, %Tool{} = tool, args) do
    case not_there?(answer) and Archived.names?(caller, tool, args) do
      true -> {:refused, {:check, plain("default", @archived, [])}}
      false -> answer
    end
  end

  def told(answer, _caller, _no_tool, _args), do: answer

  defp not_there?({:refused, {:check, said}}), do: not_there?(said)
  defp not_there?({outcome, said}) when outcome in [:failed, :invalid], do: not_there?(said)
  defp not_there?(said) when is_binary(said), do: String.contains?(said, Error.not_there())
  defp not_there?(_another), do: false

  attr(:id, :string, required: true)
  attr(:user, :map, required: true, doc: "the master on All sites")
  attr(:chosen, :string, default: nil)
  attr(:told, :any, required: true, doc: "the component that is sent the pick, `{module, id}`")
  attr(:class, :string, default: nil)

  @doc """
  "Site" over a Try it of a page of every site: a call is made on one site, and a master picks which. The
  component `told` gets it as its `site_picked` (`MishkaAutomationWeb.Control.SitePick`).
  """
  def site(assigns) do
    ~H"""
    <div
      class={["mb-3 flex flex-wrap items-center gap-x-3 gap-y-1.5", @class]}
      data-testid={@id}
      data-picked={to_string(@chosen != nil)}
    >
      <span class="text-[12.5px] font-bold text-[#3a382f]">{gettext("Site")}</span>
      <.live_component
        module={SitePick}
        id={@id <> "-pick"}
        current_user={@user}
        chosen={@chosen}
        told={@told}
        every_site={false}
        testid={@id <> "-pick"}
      />
      <span class="text-[11.5px] font-medium text-[#6f6d68]">
        {gettext("A call runs on one site, as you.")}
      </span>
    </div>
    """
  end

  attr(:result, :map, required: true)
  attr(:class, :string, required: true)
  attr(:testid, :string, required: true)

  @doc "The link to the card the box waits for, in a new tab, so the box is still there for the answer."
  def card_link(assigns) do
    ~H"""
    <.link
      :if={@result[:card]}
      href={Routes.decisions_path(@result.card)}
      target="_blank"
      rel="noopener"
      class={@class}
      data-testid={@testid}
    >
      {gettext("Open its card in a new tab")}
    </.link>
    """
  end
end
