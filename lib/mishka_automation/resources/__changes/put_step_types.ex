# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.PutStepTypes do
  @moduledoc """
  Keeps which step types a `MishkaAutomation.Workflow` holds (#63, "Used by"), so one indexed read
  finds every workflow that holds a type:

    * `live_step_types`, the types of its live version, set when a version is made (any action
      that sets `live_version_id`: the draft is then the version's own);
    * `step_types`, those of its draft and of its live version together, set whenever the draft
      or the live version changes.

  Its hook is added after the action's own (`:create`'s first draft, `:save_draft`, `:publish`),
  so it reads the draft the action put.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Resources.Changes.StepTypesOn

  @impl true
  def change(changeset, _opts, _context), do: Changeset.before_action(changeset, &put/1)

  defp put(changeset) do
    draft = changeset |> Changeset.get_attribute(:draft) |> types()

    cond do
      Changeset.changing_attribute?(changeset, :live_version_id) ->
        Changeset.force_change_attributes(changeset, %{live_step_types: draft, step_types: draft})

      Changeset.changing_attribute?(changeset, :draft) ->
        live = Changeset.get_attribute(changeset, :live_step_types) || []
        Changeset.force_change_attribute(changeset, :step_types, Enum.uniq(draft ++ live))

      true ->
        changeset
    end
  end

  @doc "The step type keys a draft holds, each once, in their order."
  @spec types(map() | nil) :: [String.t()]
  def types(draft), do: draft |> StepTypesOn.held() |> Enum.map(& &1.type) |> Enum.uniq()
end
