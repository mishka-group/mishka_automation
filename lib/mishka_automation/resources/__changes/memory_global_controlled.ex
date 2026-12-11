# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.MemoryGlobalControlled do
  @moduledoc """
  A master's save of a memory setting for every site and server (`MishkaAutomation.MemoryAction`
  `:control_node_cap` and `:control_sites`): the value is saved as the actor
  (`MishkaAutomation.Settings.Store.put/4`, site nil) before the row's transaction, as
  `MishkaAutomation.Resources.Changes.MemorySiteControlled` saves a site's state, so the
  setting's own permission holds and whoever follows it (`MishkaAutomation.Memory.Keeper`) reads
  it from the settings' memory. The row keeps the value before and after:

    * `:node_cap`: the cap in `from` and `to`, empty for the app's ceiling;
    * `:sites`: how many sites the list named in `from` and `to`, and the sites put on it and
      taken off it in `added` and `removed`.

  A settings refusal adds the error and keeps no row. After the commit it tells the open
  activity logs (`MishkaCmsCore.Activity.Behaviours.UnionSource.changed/1`).
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Memory
  alias MishkaAutomation.Memory.NodeCap
  alias MishkaAutomation.Settings.Store
  alias MishkaCmsCore.Activity.Behaviours.UnionSource
  alias MishkaCmsCore.Settings

  @impl true
  def change(changeset, _opts, context) do
    changeset
    |> Changeset.before_transaction(&saved(&1, Changeset.get_attribute(&1, :kind), context.actor))
    |> Changeset.after_transaction(&told/2)
  end

  defp saved(changeset, :node_cap, actor) do
    cap = Changeset.get_argument(changeset, :cap)
    before = Settings.get(NodeCap.key(), nil)

    kept(changeset, Store.put(actor, nil, NodeCap.key(), cap), %{
      from: text(before),
      to: text(cap)
    })
  end

  defp saved(changeset, :sites, actor) do
    ids = changeset |> Changeset.get_argument(:site_ids) |> List.wrap() |> Enum.uniq()
    before = List.wrap(Settings.get(Memory.sites_key(), []))

    kept(changeset, Store.put(actor, nil, Memory.sites_key(), ids), %{
      from: text(length(before)),
      to: text(length(ids)),
      added: ids -- before,
      removed: before -- ids
    })
  end

  defp kept(changeset, {:ok, _saved}, change),
    do: Changeset.force_change_attributes(changeset, change)

  defp kept(changeset, {:error, _refused}, _change) do
    Changeset.add_error(changeset,
      field: :kind,
      message: gettext("The settings refused it.")
    )
  end

  defp told(_changeset, {:ok, _row} = result) do
    UnionSource.changed(nil)
    result
  end

  defp told(_changeset, result), do: result

  defp text(nil), do: nil
  defp text(value), do: to_string(value)
end
