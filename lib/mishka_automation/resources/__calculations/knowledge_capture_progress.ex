# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.KnowledgeCaptureProgress do
  @moduledoc """
  How far the notes of a page of `MishkaAutomation.KnowledgeCapture` rows are indexed and
  embedded (`MishkaAutomation.Knowledge.Capture.progress/1`): three reads for the whole page, never
  one a row.
  """

  use Ash.Resource.Calculation

  alias MishkaAutomation.Knowledge.Capture

  @impl true
  def load(_query, _opts, _context), do: [:site_id, :note_id, :steps]

  @impl true
  def calculate([], _opts, _context), do: []

  def calculate(captures, _opts, _context) do
    progress = Capture.progress(captures)
    Enum.map(captures, &Map.get(progress, &1.id))
  end
end
