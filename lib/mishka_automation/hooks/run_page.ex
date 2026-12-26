# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.RunPage do
  @moduledoc """
  One run's (#57) own parts, registered on `"dashboard:page_parts"`
  (`MishkaCmsCoreWeb.Live.Admin.PageParts`) for the page `automation.run` like any other
  extension's, so the page draws ours and theirs the same way.

  `:tab`, the tabs of the step record: `log` (10), `io` (20, "Input and output"), `config` (30)
  and `cost` (40). A plugin's tab is a
  function component or a LiveComponent given `record`: `%{run:, step:, definition:, log:,
  zone:, config_note:, all:}`, the step the record shows (`step.step_run` its newest attempt, nil
  before it ran), that step in the run's definition, and the site's time zone its times are said in.

  A `:panel` of the area `cost` is drawn in the Cost tab, under its tiles, with the same `record`
  and the step's sums as `sums` (`MishkaAutomation.Spend.Page.step/5`); any other panel in the
  right column. These, `:fact` and `:header_action` hold no part of ours.
  """

  use MishkaInstaller.Event.Hook, event: "dashboard:page_parts", initial: %{priority: 10}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Plugins
  alias MishkaAutomationWeb.Run.{InputOutput, Parts}

  @page MishkaAutomation.Events.run_page()

  @doc "The key of the page whose parts these are."
  @spec page() :: String.t()
  def page, do: @page

  @impl true
  def call(%{page: @page, kind: :tab} = data), do: Plugins.append(data, :parts, tabs())

  def call(data), do: {:reply, data}

  @doc "The step record's own tabs, in the shape `PageParts.Part` takes."
  @spec tabs() :: [map()]
  def tabs do
    [
      %{key: "log", label: gettext_noop("Log"), order: 10, render: {Parts, :log}},
      %{
        key: "io",
        label: gettext_noop("Input and output"),
        order: 20,
        render: {InputOutput, :tab}
      },
      %{key: "config", label: gettext_noop("Config"), order: 30, render: {Parts, :config}},
      %{key: "cost", label: gettext_noop("Cost"), order: 40, render: {Parts, :cost}}
    ]
  end
end
