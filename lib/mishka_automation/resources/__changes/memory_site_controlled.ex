# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.MemorySiteControlled do
  @moduledoc """
  The press of a site's memory control (`MishkaAutomation.MemoryAction` `:control_site`, #142):
  a state (`:paused`, `:durable`, `:on`) is saved as the site's memory state
  (`MishkaAutomation.Memory.Control.state_key/0`) as the actor, before the row's transaction
  (the settings cache reads the saved value back in its own process), so the setting's own
  permission holds and the row keeps the state before; `:cancelled` stops the site's runs in
  flight on every node and keeps how many stopped on this node.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Memory.Control

  @impl true
  def change(changeset, _opts, context) do
    Changeset.before_transaction(
      changeset,
      &pressed(&1, Changeset.get_attribute(&1, :kind), context)
    )
  end

  defp pressed(changeset, :cancelled, _context) do
    Changeset.force_change_attribute(
      changeset,
      :count,
      Control.cancel({:site, changeset.tenant})
    )
  end

  defp pressed(changeset, state, context) do
    site_id = changeset.tenant
    from = Control.site_state(site_id)

    case MishkaCmsCore.Settings.put_as(context.actor, Control.state_key(), to_string(state),
           site_id: site_id
         ) do
      {:ok, _saved} ->
        Changeset.force_change_attributes(changeset, %{
          from: to_string(from),
          to: to_string(state)
        })

      {:error, _refused} ->
        Changeset.add_error(changeset,
          field: :kind,
          message: gettext("The site's settings refused it.")
        )
    end
  end
end
