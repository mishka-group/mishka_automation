# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Machines.LookAgain do
  @moduledoc """
  A machine whose hours, wait, projects or pause changed: the steps that wait for one of its tasks look
  again how long they wait (`MishkaAutomation.CodingTask :look_again`), instead of at the end they
  worked out before.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias MishkaAutomation.CodingTask

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn changeset, machine ->
      if changeset.data.paired_at, do: machine |> waiting(changeset.data) |> look()
      {:ok, machine}
    end)
  end

  defp waiting(%{id: id, site_id: site_id, project_ids: now}, %{project_ids: before}) do
    CodingTask
    |> Ash.Query.for_read(:engine_read, %{}, tenant: site_id, authorize?: false)
    |> Ash.Query.filter(
      kind == :step and state == :ready and project_id in ^Enum.uniq(now ++ before) and
        (is_nil(machine_id) or machine_id == ^id)
    )
    |> Ash.read!()
  end

  defp look([]), do: :ok
  defp look(tasks), do: AshOban.run_triggers(tasks, :look_again)
end
