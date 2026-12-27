# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Decisions.Asker do
  @moduledoc """
  Who asks an agent's card, small under its title: "Claude Code · key prices · acts as Lena Fischer".
  The title says the app the agent says it is, which any agent may choose; this line says the key or
  the sign-in it came with, which it cannot (`MishkaAutomation.Hub.Asked.who/1`), and the person it acts
  as, named for the one who looks (`MishkaAutomation.People.by_id/2`).

  Nothing for a card no agent asked, nor for one its reader may only know of
  (`MishkaAutomation.Resources.Preparations.Veiled`).

  A list names the people of all its cards in the one read it names people with (`acts_as/1`,
  `named/2`). `linked/2` reads whether the reader may open the client's page, for the one card that
  is open.
  """
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Hub.Asked
  alias MishkaAutomation.HubClient
  alias MishkaAutomationWeb.{Routes, SidebarMenu}

  attr(:card, :map, required: true)
  attr(:class, :any, default: "text-[12px]")

  def line(assigns) do
    assigns =
      assign(assigns,
        parts: parts(assigns.card),
        href: Ash.Resource.get_metadata(assigns.card, :client_href)
      )

    ~H"""
    <span
      :if={@parts}
      class={["mt-0.5 block font-semibold text-[#3a382f] [overflow-wrap:anywhere]", @class]}
      data-testid="card-asker"
      phx-no-format
    >{@parts.app && @parts.app <> " · "}<.link
        :if={@href}
        navigate={@href}
        class="font-extrabold text-[#4f4bcc] no-underline"
        data-testid="card-asker-client"
      >{@parts.client}</.link>{if !@href, do: @parts.client}{@parts.person && " · " <> @parts.person}</span>
    """
  end

  @doc "The line as text, for a row that is itself a button or a link; nil when the card has none."
  @spec text(map()) :: String.t() | nil
  def text(card) do
    with %{} = parts <- parts(card),
         do: [parts.app, parts.client, parts.person] |> Enum.reject(&is_nil/1) |> Enum.join(" · ")
  end

  defp parts(%{decision: %{"veiled" => true}}), do: nil

  defp parts(%{purpose: :hub, decision: %{} = decision} = card) do
    with %{} = asked <- Asked.asker(decision) do
      name = Ash.Resource.get_metadata(card, :acts_as)
      Map.put(asked, :person, name && gettext("acts as {$who}", who: name))
    end
  end

  defp parts(_card), do: nil

  @doc "The id of the person an agent's `card` acts as, for the read that names a list's people; nil for any other card."
  @spec acts_as(map()) :: String.t() | nil
  def acts_as(%{decision: %{"veiled" => true}}), do: nil
  def acts_as(%{purpose: :hub, decision: %{"acts_as" => id}}), do: id
  def acts_as(_card), do: nil

  @doc "`card` with the name of the person it acts as, from `people` (`MishkaAutomation.People.by_id/2`)."
  @spec named(map(), %{String.t() => %{name: String.t()}}) :: map()
  def named(card, people) do
    case people[acts_as(card)] do
      %{name: name} -> Ash.Resource.put_metadata(card, :acts_as, name)
      nil -> card
    end
  end

  @doc """
  `card` with the address of the client's page that asked it, when `user` may open that page: one read
  of the client as them, only for an agent's card they read whole and a page they may open.
  """
  @spec linked(map() | nil, map()) :: map() | nil
  def linked(%{purpose: :hub, decision: %{"client_id" => "" <> id}} = card, user) do
    case SidebarMenu.opens?(user, "automation.hub.client") and readable?(id, user) do
      true -> Ash.Resource.put_metadata(card, :client_href, Routes.hub_client_path(id))
      false -> card
    end
  end

  def linked(card, _user), do: card

  defp readable?(id, %{site_id: site_id} = user) do
    HubClient
    |> Ash.Query.for_read(if(site_id, do: :read, else: :master_of_calls), %{},
      actor: user,
      tenant: site_id
    )
    |> Ash.Query.filter(id == ^id)
    |> Ash.exists?()
  end
end
