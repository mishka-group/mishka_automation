# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.MemoryNodeControlled do
  @moduledoc """
  The press of a node's memory control (`MishkaAutomation.MemoryAction` `:control_node`, #142):
  the node named in `node` stops taking memory runs (`:closed`), takes them again (`:opened`) or
  stops every run in flight (`:cancelled`), through `MishkaAutomation.Memory.Control.on_node/2`,
  before the row's transaction. A node no longer heard is refused. A cancel pressed on the node
  itself keeps how many runs it stopped.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Memory.{Control, Nodes}

  @actions %{closed: :close, opened: :open, cancelled: :cancel}

  @impl true
  def change(changeset, _opts, _context),
    do: Changeset.before_transaction(changeset, &pressed/1)

  defp pressed(changeset) do
    named = Changeset.get_attribute(changeset, :node)
    kind = Changeset.get_attribute(changeset, :kind)

    case Enum.find(Nodes.list(), &(to_string(&1.node) == named)) do
      %{node: target} ->
        count = Control.on_node(Map.fetch!(@actions, kind), target)
        Changeset.force_change_attribute(changeset, :count, count)

      nil ->
        Changeset.add_error(changeset,
          field: :node,
          message: gettext("That server is not heard any more.")
        )
    end
  end
end
