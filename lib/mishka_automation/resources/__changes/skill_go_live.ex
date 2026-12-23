# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.SkillGoLive do
  @moduledoc """
  Makes the version `number` of a `MishkaAutomation.Skill` live (#262), for its `:go_live` and
  `:master_go_live`: the live one before it becomes replaced and this one live, through the
  skill's `:versions` in one transaction (the replaced one first, so the one-live identity
  holds), and the skill keeps the number as `live_version` and the version's description as its
  summary. A version is live once: a replaced one comes back as a copy
  (`MishkaAutomation.Resources.Changes.SkillGoBack`).

  Going live would run the eval suites of the steps and bots that use the skill first (#43).
  Until they exist it says so and goes on only with `confirm` true. Its one read is the skill's
  versions.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset

  @impl true
  def change(changeset, _opts, _context) do
    case Changeset.get_argument(changeset, :confirm) do
      true ->
        live(changeset, Changeset.get_argument(changeset, :number))

      _not_confirmed ->
        Changeset.add_error(changeset,
          field: :confirm,
          message:
            gettext(
              "No eval suite checks the steps that use a skill yet. Confirm to make this version live without one."
            )
        )
    end
  end

  defp live(%{data: skill} = changeset, number) do
    versions =
      skill
      |> Ash.load!(:versions, authorize?: false)
      |> Map.get(:versions)

    case Enum.find(versions, &(&1.number == number)) do
      nil ->
        Changeset.add_error(changeset,
          field: :number,
          message: gettext("This skill has no version {$number}.", number: number)
        )

      %{state: :live} ->
        changeset

      %{state: :replaced} ->
        Changeset.add_error(changeset,
          field: :number,
          message:
            gettext("Version {$number} was replaced. Go back to it to make a copy of it live.",
              number: number
            )
        )

      target ->
        input =
          versions
          |> Enum.filter(&(&1.state == :live))
          |> Enum.map(&%{id: &1.id, state: :replaced})
          |> Kernel.++([%{id: target.id, state: :live}])

        changeset
        |> Changeset.force_change_attributes(%{live_version: number, summary: target.description})
        |> Changeset.manage_relationship(:versions, input,
          on_lookup: :ignore,
          on_no_match: :error,
          on_match: {:update, :set_state},
          on_missing: :ignore
        )
    end
  end
end
