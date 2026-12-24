# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Hooks.EvalSources do
  @moduledoc """
  Adds the examples the core ships for its AI parts (`MishkaAutomation.AI.Evals.Shipped`, #335) on
  `"automation:eval:sources"`, as an extension adds its own. Stopping it in the installer leaves the
  examples a site has as they are.
  """
  use MishkaInstaller.Event.Hook, event: "automation:eval:sources", initial: %{priority: 20}

  alias MishkaAutomation.AI.Evals.Shipped
  alias MishkaAutomation.Plugins

  @impl true
  def call(data), do: Plugins.append(data, :modules, [Shipped])
end
