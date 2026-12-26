# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.NoTypedKeys do
  @moduledoc """
  A draft kept under a name takes in no key typed into a step's headers
  (`MishkaAutomation.Workflow.TypedKeys`), less one the named draft it writes over already had.
  """

  use Ash.Resource.Validation

  alias Ash.Changeset
  alias MishkaAutomation.Resources.Changes.Draft

  @impl true
  def validate(changeset, _opts, _context) do
    case Draft.refuse_keys(
           changeset,
           Changeset.get_attribute(changeset, :draft),
           changeset.data.draft
         ) do
      %{errors: []} -> :ok
      %{errors: [error | _rest]} -> {:error, error}
    end
  end
end
