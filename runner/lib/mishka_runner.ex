# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner do
  @moduledoc """
  The runner of Mishka Automation's coding agents: a small program on a machine that is not the CMS.
  It is paired with one site, asks it every few seconds for work, starts the coding agent's own
  program for it (`MishkaRunner.Agent`), and tells the site what the agent wrote and what it cost.

  It only calls out, over HTTPS; the site never calls a machine. It starts nothing the site did not
  sign (`MishkaRunner.Envelope`), and nothing without a box it has (`MishkaRunner.Box`).

  | Part | What it does |
  |---|---|
  | `MishkaRunner.CLI` | `pair`, `run`, `status` and `unpair` |
  | `MishkaRunner.Loop` | asks the site, checks the work, hands on its orders |
  | `MishkaRunner.Session` | one try of one task: the agent's program, its lines, stop, crash and resume |
  | `MishkaRunner.Check` | one round of checks of what an agent handed in |
  | `MishkaRunner.Workspace` | the copy of the repository a task works in |
  | `MishkaRunner.Home` | its folder on the machine, which only its user reads |
  | `MishkaRunner.Site` | the calls to the site |

  It knows nothing of the CMS and needs none of its packages. The shapes both sides share are the
  files in `test/fixtures/coding/` of this repository.
  """

  @version Mix.Project.config()[:version]

  @doc "The version of this program, as the site is told."
  @spec version() :: String.t()
  def version, do: @version
end
