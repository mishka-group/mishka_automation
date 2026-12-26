# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.BotTeamPage do
  @moduledoc """
  The own parts of the page of one team of bots (#58, `automation.team`, `MishkaAutomation.Events.bot_team_page/0`),
  registered on `"dashboard:page_parts"` like any other extension's:

    * `:tab`: `overview` (10), `mail` (20, its mailbox), `budget` (30), `rooms` (40), `activity` (50, its wakes) and
      `settings` (60, for whoever may change it), each given the team as `record` and `%{actor:, site_id:, record:}`;
    * `:header_action`: `hold` or `lift` (10, the person's own hold), `edit` (30) and `talk` (40, to its lead),
      each shown only when it can run.
  """

  use MishkaInstaller.Event.Hook, event: "dashboard:page_parts", initial: %{priority: 40}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Bots.Page
  alias MishkaAutomationWeb.Bots.TeamTabs
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Bots.Team

  @page MishkaAutomation.Events.bot_team_page()

  @impl true
  def call(%{page: @page, kind: kind, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ own(kind)}}

  def call(data), do: {:reply, data}

  defp own(:tab) do
    [
      tab(:overview, gettext_noop("Overview"), 10),
      :mail |> tab(gettext_noop("Mailbox"), 20) |> Map.put(:count, {TeamTabs, :open_items}),
      tab(:budget, gettext_noop("Budget and level"), 30),
      tab(:rooms, gettext_noop("Rooms"), 40),
      tab(:activity, gettext_noop("Activity"), 50),
      :settings |> tab(gettext_noop("Settings"), 60) |> Map.put(:permissions, Page.writers())
    ]
  end

  defp own(:header_action) do
    [
      action(:hold, gettext_noop("Pause the team"), "pause", 10, :may_hold?),
      action(:lift, gettext_noop("Lift your hold"), "play", 10, :holds?),
      action(:edit, gettext_noop("Edit"), "edit", 30, :here?),
      action(:talk, gettext_noop("Talk to the lead"), "chat", 40, :led?)
    ]
  end

  defp own(_kind), do: []

  defp tab(key, label, order),
    do: %{key: to_string(key), label: label, order: order, render: {TeamTabs, key}}

  defp action(key, label, icon, order, shown?),
    do: %{
      key: to_string(key),
      label: label,
      icon: icon,
      order: order,
      permissions: Page.writers(),
      shown?: {__MODULE__, shown?},
      handle: {Team, key}
    }

  @doc "Whether the team of the page is not archived."
  @spec here?(map()) :: boolean()
  def here?(%{record: %{archived_at: at}}), do: is_nil(at)

  @doc "Whether it has a lead to talk to."
  @spec led?(map()) :: boolean()
  def led?(%{record: %{lead_id: id}} = context), do: here?(context) and not is_nil(id)

  @doc "Whether the person of the page has a hold on it."
  @spec holds?(map()) :: boolean()
  def holds?(%{record: %{holds: holds}, actor: %{id: id}} = context),
    do: here?(context) and Enum.any?(holds, &(&1.by_id == id))

  @doc "Whether the person of the page may put a hold on it: they have none yet."
  @spec may_hold?(map()) :: boolean()
  def may_hold?(context), do: here?(context) and not holds?(context)
end
