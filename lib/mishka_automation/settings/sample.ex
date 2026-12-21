# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.Sample do
  @moduledoc """
  What the Settings page (#31) draws for the parts that stay samples until their rows exist: the
  coding agents' machines. The providers, their models, the jobs, their calls and the notes under
  the jobs are a site's rows (`MishkaAutomation.Settings.Providers`, #255, #265). Chat platforms,
  plugins and the hooks around a step are
  never samples: they are what mishka_installer holds (`MishkaAutomation.Settings.Channels`,
  `MishkaAutomation.Settings.Installed`, `MishkaAutomation.Settings.Pipeline`).

  Each function is a stand-in with a `# TODO:` that says what it waits for; `TODO.md`'s
  "## Settings" lists them.
  """

  @doc "How many machines run a coding agent for the site, and how many of them are idle."
  # TODO: count the paired machines once the coding agents plugin exists
  @spec machines() :: %{connected: non_neg_integer(), idle: non_neg_integer()}
  def machines, do: %{connected: 1, idle: 1}
end
