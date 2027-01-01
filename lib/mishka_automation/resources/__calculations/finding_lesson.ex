# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.FindingLesson do
  @moduledoc """
  The lesson a `MishkaAutomation.Finding` led to, as the reader may read it (`t:MishkaAutomation.Learning.Basis.lesson/0`);
  nil for none, and for a reader who reads no lessons. One query for all the findings of a read, none when none led to one.
  """

  use Ash.Resource.Calculation

  alias MishkaAutomation.Learning.Basis

  @impl true
  def load(_query, _opts, _context), do: [:lesson_id]

  @impl true
  def calculate(findings, _opts, %{actor: actor}) do
    lessons = Basis.of_findings(findings, actor)
    Enum.map(findings, &lessons[&1.id])
  end
end
