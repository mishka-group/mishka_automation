# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.PassOver do
  @moduledoc """
  Keeps that a person went on with a draft without a share of the runs (`MishkaAutomation.VersionShare
  :pass_over`), or refuses it when the workflow has runs enough (`MishkaAutomation.Learning.Share.passed_over/2`).
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Learning.Share

  @impl true
  def change(changeset, _opts, _context) do
    Changeset.before_action(changeset, fn changeset ->
      changeset
      |> Changeset.get_attribute(:workflow_id)
      |> Share.passed_over(changeset.tenant)
      |> case do
        {:ok, fields} -> Changeset.force_change_attributes(changeset, fields)
        {:error, why} -> Changeset.add_error(changeset, field: :workflow_id, message: why)
      end
    end)
  end
end
