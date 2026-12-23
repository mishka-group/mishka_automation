# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ServerToolsChanged do
  @moduledoc """
  An outside server was added, or lists other tools than before: a workflow that waited for one of them
  goes on once that is committed (`MishkaAutomation.Engine.Needs.changed/0`).
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Engine.Needs

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, server ->
      :ok = Needs.changed()
      {:ok, server}
    end)
  end

  @impl true
  def atomic(changeset, opts, context), do: {:ok, change(changeset, opts, context)}
end
