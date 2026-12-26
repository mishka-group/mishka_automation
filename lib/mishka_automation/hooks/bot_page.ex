# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.BotPage do
  @moduledoc """
  The own parts of one bot's page (#59, `automation.bot`, `MishkaAutomation.Events.bot_page/0`),
  registered on `"dashboard:page_parts"` (`MishkaCmsCoreWeb.Live.Admin.PageParts`) like any other
  extension's, so an extension adds a tab or a button the same way:

    * `:tab`: `overview` (10), `mail` (20, its mailbox), `wakes` (30), `uses` (40, what it may use) and
      `settings` (50, for whoever may change it), each given the bot as `record` and `%{actor:, site_id:,
      record:}`;
    * `:header_action`: `pause` or `resume` (10), `move` (20, to another team, but not the lead of one), `edit` (30)
      and `talk` (40), each shown only when it can run.
  """

  use MishkaInstaller.Event.Hook, event: "dashboard:page_parts", initial: %{priority: 40}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Bots.Page
  alias MishkaAutomationWeb.Bots.Tabs
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Bots.Show

  @page MishkaAutomation.Events.bot_page()

  @impl true
  def call(%{page: @page, kind: kind, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ own(kind)}}

  def call(data), do: {:reply, data}

  defp own(:tab) do
    [
      %{key: "overview", label: gettext_noop("Overview"), order: 10, render: {Tabs, :overview}},
      %{
        key: "mail",
        label: gettext_noop("Mailbox"),
        order: 20,
        render: {Tabs, :mail},
        count: {Tabs, :open_items}
      },
      %{key: "wakes", label: gettext_noop("Wakes"), order: 30, render: {Tabs, :wakes}},
      %{key: "uses", label: gettext_noop("What it may use"), order: 40, render: {Tabs, :uses}},
      %{
        key: "settings",
        label: gettext_noop("Settings"),
        order: 50,
        permissions: Page.writers(),
        render: {Tabs, :settings}
      }
    ]
  end

  defp own(:header_action) do
    [
      action(:pause, gettext_noop("Pause this bot"), "pause", 10, :on?),
      action(:resume, gettext_noop("Turn it on again"), "play", 10, :paused?),
      action(:move, gettext_noop("Move to another team"), "swap", 20, :movable?),
      action(:edit, gettext_noop("Edit"), "edit", 30, :here?),
      action(:talk, gettext_noop("Talk to it"), "chat", 40, :here?)
    ]
  end

  defp own(_kind), do: []

  defp action(key, label, icon, order, shown?),
    do: %{
      key: to_string(key),
      label: label,
      icon: icon,
      order: order,
      permissions: Page.writers(),
      shown?: {__MODULE__, shown?},
      handle: {Show, key}
    }

  @doc "Whether the bot of the page is not archived."
  @spec here?(map()) :: boolean()
  def here?(%{record: %{archived_at: at}}), do: is_nil(at)

  @doc "Whether it may go to another team: it leads none."
  @spec movable?(map()) :: boolean()
  def movable?(%{record: %{id: id, team: %{lead_id: id}}}), do: false
  def movable?(context), do: here?(context)

  @doc "Whether it may wake."
  @spec on?(map()) :: boolean()
  def on?(%{record: %{archived_at: archived, paused_at: paused}}),
    do: is_nil(archived) and is_nil(paused)

  @doc "Whether it is paused."
  @spec paused?(map()) :: boolean()
  def paused?(%{record: %{archived_at: archived, paused_at: paused}}),
    do: is_nil(archived) and not is_nil(paused)
end
