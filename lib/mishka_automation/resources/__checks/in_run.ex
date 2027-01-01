# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Checks.InRun do
  @moduledoc """
  The action comes from a run of a workflow (`MishkaAutomation.Engine.Origin.in_run?/2`) or from an agent of the hub,
  whoever it acts for. What only a person may do with their own hand forbids it:

      forbid_if InRun
  """

  use Ash.Policy.SimpleCheck

  alias MishkaAutomation.Engine.Origin

  @impl true
  def describe(_opts), do: "the action comes from a run or an agent"

  @impl true
  def match?(_actor, %{subject: %{context: %{shared: %{hub: %{}}}}}, _opts), do: true
  def match?(actor, context, _opts), do: Origin.in_run?(actor, context)
end
