# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.ChatAccounts do
  @moduledoc """
  A site's connected chat accounts (`MishkaAutomation.ChannelAccount`) on `"automation:channels"`
  (#48), so the Chat channels part of the Settings page lists each beside the plugins' own entries
  and opens its channel page (`page`). It answers only when the event names a site, in one read of
  that site's accounts, as the system: what may be listed is what the caller may already see of the
  site. An account being connected, or one that was disconnected, is not a channel. It runs after the
  plugins and before the channels made without code (priority 80).
  """

  use MishkaInstaller.Event.Hook,
    event: "automation:channels",
    initial: %{priority: 80}

  alias MishkaAutomation.{ChannelAccount, Plugins}
  alias MishkaAutomationWeb.Routes

  @live [:connected, :paused, :failing]

  @impl true
  def call(%{channel: nil, channels: channels, site_id: site_id} = state)
      when is_binary(site_id) do
    accounts =
      ChannelAccount
      |> Ash.Query.filter_input(%{state: %{in: @live}})
      |> Ash.Query.select([:id, :platform, :name, :state, :site_id])
      |> Ash.Query.sort(inserted_at: :asc, id: :asc)
      |> Ash.read!(tenant: site_id, authorize?: false, page: false)
      |> Enum.map(&entry/1)

    {:reply, %{state | channels: channels ++ accounts}}
  end

  def call(state), do: {:reply, state}

  defp entry(account),
    do: %{
      key: "account.#{account.id}",
      label: label(account.platform),
      icon: "chat",
      connection_kind: "chat_account",
      summary: account.name,
      account: account.state,
      page: Routes.channel_path(account.platform)
    }

  defp label(platform) do
    case Plugins.fetch(:platforms, platform) do
      {:ok, module} -> module.info().label
      :error -> platform
    end
  end
end
