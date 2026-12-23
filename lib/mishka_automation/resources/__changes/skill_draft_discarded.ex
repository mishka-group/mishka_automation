# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.SkillDraftDiscarded do
  @moduledoc """
  Drops the draft that waits on a `MishkaAutomation.Skill` with its files, for its
  `:discard_draft` and `:master_discard_draft`, through the skill's `:versions`. The live version is
  not touched. A skill with no live version is only its draft, so it is removed instead of left
  empty. `discard/2` is also how a new version takes the waiting draft's place
  (`MishkaAutomation.Resources.Changes.SkillFolder`).
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset

  @impl true
  def change(%{data: %{live_version: nil}} = changeset, _opts, _context),
    do:
      Changeset.add_error(changeset,
        field: :id,
        message:
          gettext("This skill is only its draft. Remove the skill, or upload another version.")
      )

  def change(%{data: skill} = changeset, _opts, _context) do
    skill
    |> Ash.load!(:versions, authorize?: false)
    |> Map.get(:versions)
    |> Enum.filter(&(&1.state == :draft))
    |> case do
      [] -> Changeset.add_error(changeset, field: :id, message: gettext("No draft waits."))
      drafts -> discard(changeset, drafts)
    end
  end

  @doc "Drops `drafts`, versions of the changeset's skill, with the action."
  @spec discard(Changeset.t(), [struct()]) :: Changeset.t()
  def discard(changeset, []), do: changeset

  def discard(changeset, drafts),
    do:
      Changeset.manage_relationship(changeset, :versions, Enum.map(drafts, &%{id: &1.id}),
        on_lookup: :ignore,
        on_no_match: :error,
        on_match: {:destroy, :discard},
        on_missing: :ignore
      )
end
