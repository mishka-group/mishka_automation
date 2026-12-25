# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.TellLog do
  @moduledoc """
  A write the Control room's log tells of, by a function of `MishkaAutomation.Run.SiteLines` that takes
  the written row:

      change {MishkaAutomation.Resources.Changes.TellLog, line: :connection}

  The line is written after the row, in its transaction. A coding task has one (`line: :session`) when
  the write ends it, not when it was over before.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.CodingTask
  alias MishkaAutomation.Run.SiteLines

  @lines [:connection, :level, :session]

  @impl true
  def init(opts) do
    case opts[:line] in @lines do
      true -> {:ok, opts}
      false -> {:error, "expected :line to be one of #{inspect(@lines)}"}
    end
  end

  @impl true
  def change(changeset, opts, _context) do
    Changeset.after_action(changeset, fn %{data: before}, row ->
      :ok = tell(opts[:line], row, before)
      {:ok, row}
    end)
  end

  defp tell(:connection, call, _before), do: SiteLines.connection(call)
  defp tell(:level, change, _before), do: SiteLines.level(change)

  defp tell(:session, task, before) do
    case {before.state in CodingTask.ended(), task.state in CodingTask.ended()} do
      {false, true} -> SiteLines.session(task)
      _goes_on_or_was_over -> :ok
    end
  end
end
