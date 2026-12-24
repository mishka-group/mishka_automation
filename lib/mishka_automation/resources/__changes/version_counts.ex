# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.VersionCounts do
  @moduledoc """
  The counts a `MishkaAutomation.Version` keeps for the Workflows page: its steps, its AI and
  agent steps and its tool calls, read from the step types of its definition, and what each of its
  starts needs (`MishkaAutomation.Engine.Needs.of_version/2`). Only the steps a person made count, not the ones a group or a pipe compiled to
  (`MishkaAutomation.Workflow.Draft.made?/1`).
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Engine.Needs
  alias MishkaAutomation.Workflow.{Definition, Draft}

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Changeset.get_attribute(:definition)
    |> build()
    |> put(changeset)
  end

  defp build(%{} = stored), do: Definition.builder(stored)
  defp build(_stored), do: :error

  defp put({:ok, definition}, changeset) do
    kinds =
      definition.steps
      |> Enum.reject(&Draft.made?/1)
      |> Enum.map(&Definition.step_type_info(&1).kind)

    counts = %{
      step_count: length(kinds),
      ai_step_count: Enum.count(kinds, &(&1 in [:ai, :agent])),
      tool_count: Enum.count(kinds, &(&1 == :tool)),
      needs: Needs.of_version(definition, Changeset.get_attribute(changeset, :workflow_id))
    }

    Changeset.force_change_attributes(changeset, counts)
  end

  defp put(_result, changeset),
    do:
      Changeset.add_error(changeset,
        field: :definition,
        message: gettext("This is not a workflow that can run.")
      )
end
