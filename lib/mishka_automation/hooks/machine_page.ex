# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.MachinePage do
  @moduledoc """
  The tabs of a machine's page (`automation.agents.machine`,
  `MishkaAutomation.Events.machine_page/0`, #71), on `"dashboard:page_parts"`
  (`MishkaCmsCoreWeb.Live.Admin.PageParts`) as an extension adds one of its own. Each is given the
  machine as `record` and `%{actor:, site_id:, record:, may_write?:, form_round:, dirty?:, log:, steps:}`:

    * `overview` (10), `tasks` (20), `steps` (30), `activity` (40): what it is, what it took, the
      steps set to run on it and what its agent called;
    * `settings` (50): its name, owner, limits and projects, for who may change it.
  """

  use MishkaInstaller.Event.Hook, event: "dashboard:page_parts", initial: %{priority: 10}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{CodingMachine, Plugins}
  alias MishkaAutomationWeb.Coding.MachineTabs

  @page MishkaAutomation.Events.machine_page()

  @impl true
  def call(%{page: @page, kind: :tab} = data), do: Plugins.append(data, :parts, tabs())
  def call(data), do: {:reply, data}

  @doc "A machine's own tabs, in the shape `PageParts.Part` takes."
  @spec tabs() :: [map()]
  def tabs,
    do: [
      %{
        key: "overview",
        label: gettext_noop("Overview"),
        order: 10,
        render: {MachineTabs, :overview}
      },
      %{key: "tasks", label: gettext_noop("Tasks"), order: 20, render: {MachineTabs, :tasks}},
      %{
        key: "steps",
        label: gettext_noop("Steps here"),
        order: 30,
        render: {MachineTabs, :steps}
      },
      %{
        key: "activity",
        label: gettext_noop("Activity"),
        order: 40,
        render: {MachineTabs, :activity}
      },
      %{
        key: "settings",
        label: gettext_noop("Settings"),
        order: 50,
        permissions: CodingMachine.writers(),
        render: {MachineTabs, :settings}
      }
    ]
end
