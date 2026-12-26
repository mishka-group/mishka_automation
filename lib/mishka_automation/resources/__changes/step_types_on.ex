# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.StepTypesOn do
  @moduledoc """
  Refuses a new version of a workflow that holds a step whose type is turned off on its site
  (`MishkaAutomation.StepTypeSwitch`), with one error on `:draft` per such step, so the builder and
  a form show it where they show the other publish problems.

  It runs on every action that makes a version (`:publish`, `:restore`, and any other that sets
  `live_version_id`): its hook is added after the action's own, so it reads the draft the new
  version was made from, and an error rolls the version back with the rest of the action. A
  missing step type (no plugin brings it) is already refused when the draft is built
  (`MishkaAutomation.Workflow.Definition`). Live versions are not touched.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Changeset
  alias MishkaAutomation.Resources.Changes.{Draft, Helpers}
  alias MishkaAutomation.StepType

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Helpers.foreseen(&refuse/1)
    |> Changeset.before_action(&refuse/1)
  end

  defp refuse(changeset) do
    case Changeset.changing_attribute?(changeset, :live_version_id) do
      true ->
        changeset
        |> Changeset.get_attribute(:draft)
        |> off(changeset.tenant)
        |> Enum.reduce(changeset, fn step, acc ->
          Changeset.add_error(acc, field: :draft, message: sentence(step))
        end)

      false ->
        changeset
    end
  end

  defp sentence(step) do
    plain(
      "default",
      gettext_noop(
        "Step {$step}: \"{$type}\" is turned off on this site. A new version with it cannot be published until it is on again."
      ),
      step: step.name,
      type: step.type
    )
  end

  @doc """
  The steps of `draft` whose type is turned off on `site_id`, as `held/1` gives them: what refuses a
  new version, and what the editor's Audit says before it. One query, none for a draft with no step.
  """
  @spec off(map() | nil, String.t() | nil) :: [
          %{id: String.t() | nil, name: String.t(), type: String.t()}
        ]
  def off(draft, site_id) do
    case held(draft) do
      [] ->
        []

      steps ->
        off = StepType.off_keys(site_id)
        Enum.filter(steps, &(&1.type in off))
    end
  end

  @doc """
  The steps of a draft as stored data (string keys) or as a caller gave it (atom keys), each
  `%{id, name, type}`; a step with no type is left out.
  """
  @spec held(map() | nil) :: [%{id: String.t() | nil, name: String.t(), type: String.t()}]
  def held(draft) when is_map(draft) do
    for step <- List.wrap(Draft.get(draft, ["steps"])),
        is_map(step),
        type = value(step, "type"),
        is_binary(type) do
      id = value(step, "id")
      %{id: id, name: value(step, "name") || id || type, type: type}
    end
  end

  def held(_draft), do: []

  defp value(step, key), do: Draft.get(step, [key])
end
