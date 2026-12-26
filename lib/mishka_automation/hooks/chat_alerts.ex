# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.ChatAlerts do
  @moduledoc """
  A room of the site's chats as a place an alert goes to (`MishkaAutomation.Alert.Deliver`,
  `"automation:alert:deliver"`, #48): the form offers the rooms its person may read, and an alert that
  tells puts its words in the room's queue, with a button that opens the Control room's log where the
  site has an https address. Another key than a room's is left alone.
  """

  use MishkaInstaller.Event.Hook,
    event: "automation:alert:deliver",
    initial: %{priority: 80}

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Channels
  alias MishkaAutomation.Channels.{Accounts, Rooms}

  @impl true
  def call(%{alert: nil, targets: targets, site_id: site_id, actor: actor} = state) do
    rooms = for {words, key} <- Rooms.options(site_id, actor), do: %{key: key, label: words}
    {:reply, %{state | targets: targets ++ rooms}}
  end

  def call(%{alert: %{} = alert, target: "room." <> _id = key, message: message} = state) do
    case Rooms.fetch(alert.site_id, key) do
      nil -> {:reply, state}
      room -> {:reply, %{state | delivered: sent?(alert, room, message)}}
    end
  end

  def call(state), do: {:reply, state}

  defp sent?(alert, room, message) do
    said = %{
      text: "**#{message.title}**\n#{message.body}",
      buttons: open(message.link, alert.site_id)
    }

    match?({:ok, _id}, Channels.deliver(alert.site_id, room.id, said, key(alert)))
  end

  # An alert tells at most once a minute, and one telling is one message.
  defp key(alert), do: "alert:#{alert.id}:#{div(System.os_time(:second), 60)}"

  defp open(link, site_id) when is_binary(link) do
    case site_id |> Accounts.host() |> MishkaCmsCore.Helpers.site_url(link) do
      "https://" <> _rest = url -> [%{label: gettext("Open it"), url: url}]
      _no_public_address -> []
    end
  end

  defp open(_none, _site_id), do: []
end
