# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.EvalSuitePage do
  @moduledoc """
  The tabs of an eval suite's page (`automation.eval_suite`, `MishkaAutomation.Events.eval_suite_page/0`,
  #69, #242), registered on `"dashboard:page_parts"` (`MishkaCmsCoreWeb.Live.Admin.PageParts`)
  like any other extension's, so Stage 9 adds its Models tab, and an extension its own, the same
  way. Each tab is given the suite as `record` and `%{actor:, site_id:, record:, cases_state:,
  may_manage?:}`:

    * `cases` (10, counted): the suite's cases (`MishkaAutomationWeb.Evals.SuiteTabs.cases/1`);
    * `runs` (20): its runs, newest first (`runs/1`);
    * `settings` (30): its bar, what a failure stops and when it runs (`settings/1`).
  """

  use MishkaInstaller.Event.Hook, event: "dashboard:page_parts", initial: %{priority: 10}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Plugins
  alias MishkaAutomationWeb.Evals.SuiteTabs

  @page MishkaAutomation.Events.eval_suite_page()

  @impl true
  def call(%{page: @page, kind: :tab} = data), do: Plugins.append(data, :parts, tabs())

  def call(data), do: {:reply, data}

  @doc "An eval suite's own tabs, in the shape `PageParts.Part` takes."
  @spec tabs() :: [map()]
  def tabs,
    do: [
      %{
        key: "cases",
        label: gettext_noop("Cases"),
        order: 10,
        count: {__MODULE__, :cases},
        render: {SuiteTabs, :cases}
      },
      %{key: "runs", label: gettext_noop("Runs"), order: 20, render: {SuiteTabs, :runs}},
      %{
        key: "settings",
        label: gettext_noop("Settings"),
        order: 30,
        render: {SuiteTabs, :settings}
      }
    ]

  @doc "The tab count of Cases: the suite's cases."
  @spec cases(map()) :: non_neg_integer()
  def cases(%{cases_count: count}) when is_integer(count), do: count
  def cases(_suite), do: 0
end
