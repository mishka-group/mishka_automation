# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Routes do
  @moduledoc """
  Mishka Automation's routes, mounted by the CMS through `MishkaCmsCore.ExtensionRouter`: the host
  lists `MishkaAutomationWeb` in `config :mishka_cms_core, extensions: [...]`, and its router's
  `extension_routes(:admin)` puts each `:admin` route under `/admin/dashboard`, behind sign-in.

  Every page here is also an item of `MishkaAutomationWeb.SidebarMenu`, which holds its gate.
  """

  @behaviour MishkaCmsCore.ExtensionRouter

  @impl true
  def routes(:admin) do
    [
      {:live, "/automation", MishkaAutomationWeb.Live.Admin.Dashboard.Home.Index, :index},
      {:live, "/automation/workflows", MishkaAutomationWeb.Live.Admin.Dashboard.Workflows.Index,
       :index}
    ]
  end

  def routes(_type), do: []
end
