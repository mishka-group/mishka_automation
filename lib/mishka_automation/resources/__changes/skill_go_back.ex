# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.SkillGoBack do
  @moduledoc """
  Makes a copy of the replaced version `number` of a `MishkaAutomation.Skill` live, for its
  `:go_back` and `:master_go_back`: a new version with the same files, the `reason` as what
  changed and the number it copies (`copy_of`), and the live one before it replaced, in one
  transaction. Nothing is deleted and no version is live twice, so a run that goes on still reads
  the version it started with. A draft that waits stays.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset

  @impl true
  def change(%{data: skill} = changeset, _opts, context) do
    number = Changeset.get_argument(changeset, :number)

    versions =
      skill
      |> Ash.load!(:versions, authorize?: false)
      |> Map.get(:versions)

    case Enum.find(versions, &(&1.number == number and &1.state == :replaced)) do
      nil ->
        Changeset.add_error(changeset,
          field: :number,
          message:
            gettext("This skill has no older version {$number} to go back to.", number: number)
        )

      older ->
        copied(changeset, Ash.load!(older, :files, authorize?: false), versions, context.actor)
    end
  end

  defp copied(changeset, older, versions, actor) do
    next = versions |> Enum.map(& &1.number) |> Enum.max() |> Kernel.+(1)

    copy = %{
      number: next,
      description: older.description,
      note: Changeset.get_argument(changeset, :reason),
      by_id: actor && Map.get(actor, :id),
      copy_of: older.number,
      state: :live,
      files: Enum.map(older.files, &Map.take(&1, [:path, :kind, :text, :tokens]))
    }

    changeset
    |> Changeset.force_change_attributes(%{live_version: next, summary: older.description})
    |> Changeset.manage_relationship(:versions, replaced(versions),
      on_lookup: :ignore,
      on_no_match: :error,
      on_match: {:update, :set_state},
      on_missing: :ignore
    )
    |> Changeset.manage_relationship(:versions, [copy],
      type: :create,
      on_no_match: {:create, :write}
    )
  end

  defp replaced(versions),
    do: for(%{state: :live, id: id} <- versions, do: %{id: id, state: :replaced})
end
