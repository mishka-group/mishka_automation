# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.KnowledgeNoteSaid do
  @moduledoc """
  Whether search finds a note just kept, in words (`MishkaAutomation.Knowledge.BeforeSave.said/1`),
  for the answer of `knowledge.save`: a model told only `state: needs_approval` tells its person
  that the note can be searched. Nil for a note a person marked old or archived. No query.

      calculate :said, :string, MishkaAutomation.Resources.Calculations.KnowledgeNoteSaid
  """

  use Ash.Resource.Calculation

  alias MishkaAutomation.Knowledge.BeforeSave

  @impl true
  def load(_query, _opts, _context), do: [:state, :scope]

  @impl true
  def calculate(notes, _opts, _context), do: Enum.map(notes, &said/1)

  defp said(%{state: :needs_approval, scope: :personal}), do: BeforeSave.said_own()
  defp said(%{state: :needs_approval}), do: BeforeSave.said(true)
  defp said(%{state: :fresh}), do: BeforeSave.said(false)
  defp said(_old_or_archived), do: nil
end
