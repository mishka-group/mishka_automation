# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Why do
  @moduledoc """
  The reasons of a run that tries something beside what a suite's work uses now, so it is never the
  suite's own result (#332, #334, #338):

  | `why` | What it tries |
  |---|---|
  | `publish` | a workflow's draft, before its publish (`MishkaAutomation.Evals.Publish`) |
  | `model` | the same work on another model (`MishkaAutomation.Evals.OnModel`) |
  | `skill` | the same work with a skill's draft version (`MishkaAutomation.Evals.OnSkill`) |
  | `lesson` | the same work with a proposed lesson (`MishkaAutomation.Learning.Trial`) |
  | `fallback` | the same work on the models its jobs fall back to, after a night that asked or a model's trial (`MishkaAutomation.Evals.OnModel.fallback/1`) |

  Each is put beside the answers of what runs now, and those that are missing are asked first in a run
  of their own (`baseline`). A publish makes the run of its draft the suite's own afterwards.
  """

  @tried ~w(publish model skill lesson fallback)
  @aside @tried ++ ["baseline"]

  @doc "The reasons of a run that tries something else than what runs now."
  @spec tried() :: [String.t()]
  def tried, do: @tried

  @doc "Those, and the run that asks what they are put beside."
  @spec aside() :: [String.t()]
  def aside, do: @aside

  @doc "Whether a run for `why` tries something else than what runs now."
  defguard is_tried(why) when why in @tried

  @doc """
  Whether a run for `why` is no result of its suite.

      iex> import MishkaAutomation.Evals.Why
      iex> for why <- ["night", "model", "baseline"], do: is_aside(why)
      [false, true, true]
  """
  defguard is_aside(why) when why in @aside
end
