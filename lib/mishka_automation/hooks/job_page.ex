# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.JobPage do
  @moduledoc """
  The tabs of a coding task's page (`automation.agents.job`, `MishkaAutomation.Events.job_page/0`, #70),
  on `"dashboard:page_parts"` (`MishkaCmsCoreWeb.Live.Admin.PageParts`) as an extension adds one of its
  own. Each is given the task as `record` and
  `%{actor:, site_id:, record:, may_write?:, round:, diff:, file:}`:

    * `changes` (20): the files its agent handed in, and the change of one;
    * `checks` (30): what the server's checks say of it, the evidence and the fix rounds.
  """

  use MishkaInstaller.Event.Hook, event: "dashboard:page_parts", initial: %{priority: 10}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Plugins
  alias MishkaAutomationWeb.Coding.{ChangesTab, ChecksTab}

  @page MishkaAutomation.Events.job_page()

  @impl true
  def call(%{page: @page, kind: :tab} = data), do: Plugins.append(data, :parts, tabs())
  def call(data), do: {:reply, data}

  @doc "A task's own tabs, in the shape `PageParts.Part` takes."
  @spec tabs() :: [map()]
  def tabs,
    do: [
      %{key: "changes", label: gettext_noop("Changes"), order: 20, render: {ChangesTab, :tab}},
      %{key: "checks", label: gettext_noop("Checks"), order: 30, render: {ChecksTab, :tab}}
    ]
end
