# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.FirstPublisher do
  @moduledoc """
  Makes the person who creates a `MishkaAutomation.Project` its first publisher, in the same
  transaction, through the `:members` relationship and `MishkaAutomation.ProjectMember`'s `:first`
  action, which nothing else may call. A project made with no actor (a seed or an import run by
  the system) starts with no member; a person holding all of Automation then manages it.
  """

  use Ash.Resource.Change

  alias Ash.Changeset

  @impl true
  def change(changeset, _opts, %{actor: %{id: user_id}}) do
    Changeset.manage_relationship(changeset, :members, [%{user_id: user_id, role: :publisher}],
      type: :create,
      on_no_match: {:create, :first}
    )
  end

  def change(changeset, _opts, _context), do: changeset
end
