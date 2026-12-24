# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.Duplicate do
  @moduledoc """
  A copy of the workflow `:workflow_id` (#56, "Duplicate"): a draft named "<name> (copy)" at
  level 1, in the same project, with the same owner, the same draft (its steps and its trigger)
  and the same settings, how it runs among them. The person reads the workflow they copy, so one
  they may not see is "not found"; making the copy needs the `editor` role in its project, as
  making any workflow does.

  The level starts again at 1: trust is earned by each workflow's own runs, and the toast says so.
  How it runs is a setting like the rest: a copy of a memory workflow runs in memory too, unless a
  master has since turned memory runs off for the site (`MishkaAutomation.Memory.on?/1`), when it
  runs durable, as `MishkaAutomation.Resources.Validations.MemoryOn` would let no one choose
  memory there.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Changeset
  alias MishkaAutomation.Resources.Changes.Draft

  @settings [
    :max_run_seconds,
    :remind_after_minutes,
    :card_wait_hours,
    :card_then,
    :tell_owner,
    :max_parallel_runs,
    :step_retries,
    :keep_days,
    :memory_at_once,
    :refused_before_skip,
    :while_refused,
    :starts_wait_most,
    :starts_wait_hours,
    :starter_permission
  ]

  @doc "The settings a copy takes from the workflow it copies."
  @spec settings() :: [atom()]
  def settings, do: @settings

  @impl true
  def change(changeset, _opts, context) do
    id = Changeset.get_argument(changeset, :workflow_id)

    case MishkaAutomation.get_workflow(id, actor: context.actor, tenant: changeset.tenant) do
      {:ok, source} ->
        copy(changeset, source)

      {:error, _not_found} ->
        Changeset.add_error(changeset,
          field: :workflow_id,
          message: gettext("This workflow is not here any more.")
        )
    end
  end

  defp copy(changeset, source) do
    name =
      String.slice(plain("default", gettext_noop("{$name} (copy)"), name: source.name), 0, 120)

    draft =
      (source.draft || %{})
      |> Map.update("meta", %{"name" => name}, &Map.put(&1 || %{}, "name", name))
      |> Map.update("limits", %{"level" => 1}, &Map.put(&1 || %{}, "level", 1))

    changeset
    |> Changeset.force_change_attributes(
      source
      |> Map.take(@settings)
      |> Map.merge(%{
        name: name,
        project_id: source.project_id,
        owner_id: source.owner_id,
        run_mode: run_mode(source)
      })
    )
    |> Draft.put(draft)
    |> Changeset.force_change_attribute(:level, 1)
  end

  defp run_mode(%{run_mode: :memory, site_id: site_id}) do
    if MishkaAutomation.Memory.on?(site_id), do: :memory, else: :durable
  end

  defp run_mode(_durable), do: :durable
end
