# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Hooks.RunPage do
  @moduledoc """
  Adds One run's Turns tab (`ai.turns`, #260) on `"dashboard:page_parts"`, as an extension adds a
  tab: a run with an agent step (`ai.agent`) shows its turns
  (`MishkaAutomationWeb.AI.Run.Turns`), after the core's Log, Input and output, Config and Cost.
  """

  use MishkaInstaller.Event.Hook, event: "dashboard:page_parts", initial: %{priority: 20}
  use Gettext, backend: MishkaCmsCore.Gettext

  @page MishkaAutomation.Events.run_page()
  @turns MishkaAutomationWeb.AI.Run.Turns

  @impl true
  def call(%{page: @page, kind: :tab, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ [tab()]}}

  def call(data), do: {:reply, data}

  @doc "The Turns tab, in the shape `PageParts.Part` takes."
  @spec tab() :: map()
  def tab,
    do: %{
      key: "ai.turns",
      label: gettext_noop("Turns"),
      order: 50,
      component: @turns,
      shown?: {@turns, :shown?}
    }
end
