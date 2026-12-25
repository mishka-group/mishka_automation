# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.TopbarBands do
  @moduledoc """
  Puts the "Master view" band (`MishkaAutomationWeb.MasterBand`) under the admin top bar of every
  Automation page while a master looks at All sites (#75), on the core's `"topbar:bands"` event
  (`MishkaCmsCore.Layouts.TopbarBands`). A site's own people, a master in one site and the pages of
  the CMS and of other extensions get none. It asks the database nothing.
  """

  use MishkaInstaller.Event.Hook, event: "topbar:bands", initial: %{priority: 50}

  alias MishkaAutomationWeb.{MasterBand, Routes}
  alias MishkaCmsCore.Accounts.AdminSite

  @impl true
  def call(%{bands: bands, current_user: user, current_path: path} = data) do
    case Routes.automation?(path) and AdminSite.chosen(user) == AdminSite.all() do
      true -> {:reply, %{data | bands: bands ++ [band()]}}
      false -> {:reply, data}
    end
  end

  def call(data), do: {:reply, data}

  defp band, do: %{id: "automation-master-band", priority: 10, render: &MasterBand.render/1}
end
