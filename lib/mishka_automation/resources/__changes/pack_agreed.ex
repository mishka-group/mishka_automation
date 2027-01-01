# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.PackAgreed do
  @moduledoc """
  The card about a `MishkaAutomation.CheckPack` was answered (`MishkaAutomation.Hooks.PackCheckAnswered`): a yes does
  what was asked (`MishkaAutomation.Evals.PackRule`), a no leaves it as it is. With the row locked.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Evals.{PackRule, Packs}
  alias MishkaAutomation.People

  @whole PackRule.whole()

  @impl true
  def change(changeset, _opts, %{actor: actor}) do
    Changeset.before_action(changeset, fn changeset ->
      locked = PackRule.locked(changeset.data)
      id = Changeset.get_argument(changeset, :check_id)
      asked = PackRule.asked(locked, id)

      case asked && Changeset.get_argument(changeset, :yes) do
        nil -> changeset
        true -> done(%{changeset | data: locked}, id, asked, actor)
        false -> let_be(%{changeset | data: locked}, id)
      end
    end)
  end

  defp let_be(%{data: %{overrides: overrides}} = changeset, id) do
    left =
      case Map.delete(overrides[id], "asked") do
        empty when empty == %{} -> Map.delete(overrides, id)
        kept -> Map.put(overrides, id, kept)
      end

    Changeset.force_change_attribute(changeset, :overrides, left)
  end

  defp done(%{data: pack} = changeset, @whole, asked, _actor),
    do:
      Changeset.force_change_attributes(changeset, %{
        off_at: DateTime.utc_now(),
        off_reason: asked["reason"],
        overrides: Map.delete(pack.overrides, @whole)
      })

  defp done(%{data: pack} = changeset, id, %{"remove" => true}, _actor),
    do:
      Changeset.force_change_attributes(changeset, %{
        checks: Enum.reject(pack.checks, &(&1["id"] == id)),
        overrides: Map.delete(pack.overrides, id)
      })

  defp done(%{data: pack} = changeset, id, asked, actor) do
    case Enum.any?(Packs.of_row(pack).checks, &(&1.id == id)) do
      true ->
        set = Map.put(asked, "agreed_by", People.kept(actor))
        Changeset.force_change_attribute(changeset, :overrides, Map.put(pack.overrides, id, set))

      false ->
        message = gettext("This check is not in the pack any more.")
        Changeset.add_error(changeset, field: :check_id, message: message)
    end
  end
end
