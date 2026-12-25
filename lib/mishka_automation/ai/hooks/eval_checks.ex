# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Hooks.EvalChecks do
  @moduledoc """
  Adds the checks a judge reads (#333) on `"automation:checks"`, as an extension adds its own: a rule in a
  person's words (`MishkaAutomation.AI.Evals.Written`), and whether the judge agrees with a person
  (`MishkaAutomation.AI.Evals.Agrees`). Stopping it in the installer leaves the rules plain code reads.
  """
  use MishkaInstaller.Event.Hook, event: "automation:checks", initial: %{priority: 20}

  alias MishkaAutomation.AI.Evals.{Agrees, Written}
  alias MishkaAutomation.Plugins

  @impl true
  def call(data), do: Plugins.append(data, :modules, [Written, Agrees])
end
