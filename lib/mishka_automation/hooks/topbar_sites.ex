# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.TopbarSites do
  @moduledoc """
  The number of workflows on each row of a master's site switcher, All sites with the sum, on every
  Automation page (#75), on the core's `"topbar:sites"` event
  (`MishkaCmsCore.Layouts.SiteSwitcher`). The numbers are the ones beside "Workflows" in the menu
  (`MishkaAutomation.Resources.Notifiers.CountWorkflows.shown/1`), read from memory; a master who
  may not open Workflows gets none.
  """

  use MishkaInstaller.Event.Hook, event: "topbar:sites", initial: %{priority: 50}

  alias MishkaAutomation.Resources.Notifiers.CountWorkflows
  alias MishkaAutomationWeb.{Routes, SidebarMenu}

  @impl true
  def call(%{sites: sites, current_user: user, current_path: path} = data) do
    with true <- Routes.automation?(path) and SidebarMenu.opens?(user, "automation.workflows"),
         %{all: all, sites: counts} <- sites |> Enum.map(& &1.id) |> CountWorkflows.shown() do
      rows = Enum.map(sites, &%{&1 | count: counts[&1.id]})
      {:reply, Map.merge(data, %{sites: rows, all: %{count: all}})}
    else
      _no_numbers -> {:reply, data}
    end
  end

  def call(data), do: {:reply, data}
end
