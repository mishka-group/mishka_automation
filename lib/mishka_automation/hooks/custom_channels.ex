# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.CustomChannels do
  @moduledoc """
  Automation's own provider on `"automation:channels"` (#191): the channels a site admin made
  without code (`MishkaAutomation.Channel`) join the plugins' platforms, so everything that lists
  chat platforms (`MishkaAutomation.Settings.Channels.all/1`) lists them too, each with its key
  (`custom.<slug>`), `custom: true`, its connection as its account and `POST /path` as its
  summary. It answers only when the event names a site (`site_id`), in one read of that site's
  channels, as the system: what may be listed is what the caller may already see of the site.
  It runs last (priority 90), after every plugin.
  """

  use MishkaInstaller.Event.Hook,
    event: "automation:channels",
    initial: %{priority: 90}

  alias MishkaAutomation.Channel

  @impl true
  def call(%{channel: nil, channels: channels, site_id: site_id} = state)
      when is_binary(site_id) do
    custom =
      Channel
      |> Ash.Query.select([:id, :name, :slug, :connection, :method, :path, :site_id])
      |> Ash.Query.sort(name: :asc, id: :asc)
      |> Ash.read!(tenant: site_id, authorize?: false, page: false)
      |> Enum.map(&platform/1)

    {:reply, %{state | channels: channels ++ custom}}
  end

  def call(state), do: {:reply, state}

  @doc "The platform a channel is listed as."
  @spec platform(Channel.t()) :: map()
  def platform(channel),
    do: %{
      key: Channel.key(channel),
      label: to_string(channel.name),
      icon: "chat",
      connection_kind: "custom",
      connection: to_string(channel.connection),
      summary: Channel.sent_as(channel),
      custom: true
    }
end
