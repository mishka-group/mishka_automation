# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Tasks.Lines do
  @moduledoc """
  Writes the lines a runner told (`MishkaAutomation.Coding.Dispatch.Told`) to the log of its task, in their
  order, after the last line there. `MishkaAutomation.Coding.Tasks.Log` writes the one line of every other
  action.
  """

  use Ash.Resource.Change

  import Ash.Expr

  alias Ash.Changeset
  alias MishkaAutomation.CodingLine

  @tags %{"turn" => :turn, "git" => :git}

  @impl true
  def change(changeset, _opts, _context) do
    case Changeset.get_argument(changeset, :lines) do
      [] ->
        changeset

      lines ->
        count = length(lines)

        changeset
        |> Changeset.atomic_update(:line_count, expr(line_count + ^count))
        |> Changeset.after_action(fn _changeset, task -> written(task, lines, count) end)
    end
  end

  defp written(task, lines, count) do
    lines
    |> Enum.with_index(task.line_count - count + 1)
    |> Enum.map(fn {line, number} ->
      %{
        task_id: task.id,
        number: number,
        turn: line.turn,
        tag: Map.fetch!(@tags, line.tag),
        text: line.text
      }
    end)
    |> Ash.bulk_create(CodingLine, :write,
      tenant: task.site_id,
      authorize?: false,
      return_errors?: true,
      stop_on_error?: true,
      notify?: true
    )
    |> case do
      %{status: :success} -> {:ok, task}
      %{errors: [error | _more]} -> {:error, error}
    end
  end
end
