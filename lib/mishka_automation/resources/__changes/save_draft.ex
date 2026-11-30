# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.SaveDraft do
  @moduledoc "Keeps the Builder's draft as it is, with what is still wrong with it."

  use Ash.Resource.Change

  alias MishkaAutomation.Resources.Changes.Draft

  @impl true
  def change(changeset, _opts, _context),
    do: Draft.put(changeset, Ash.Changeset.get_argument(changeset, :draft))
end
