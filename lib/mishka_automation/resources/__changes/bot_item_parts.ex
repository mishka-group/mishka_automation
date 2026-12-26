# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BotItemParts do
  @moduledoc """
  What a move of a `MishkaAutomation.BotItem` means for the item it is a part of, for its own parts and for the step that gave it, each a job in
  the item's transaction:

    * a part that ended is told to the item it belongs to (its trigger `:gather`);
    * an item a workflow gave (`MishkaAutomation.Bots.Errand`) that ended is told to its step (`:tell_step`);
    * an item that waits for its parts no more lets go those that are still open (`:left_over`).

  Every five minutes the triggers' schedulers find what a job missed. One query for an item that moved.
  """

  use Ash.Resource.Change

  alias MishkaAutomation.BotItem

  require Ash.Query

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, item ->
      told(item)
      let_go(item)
      {:ok, item}
    end)
  end

  defp told(%{parent_id: parent_id, ended_at: %DateTime{}} = item) when is_binary(parent_id),
    do:
      AshOban.run_trigger(%BotItem{id: parent_id, site_id: item.site_id}, :gather,
        tenant: item.site_id,
        args: %{part: item.id}
      )

  defp told(%{step_key: key, ended_at: %DateTime{}} = item) when is_binary(key),
    do: AshOban.run_trigger(item, :tell_step, tenant: item.site_id)

  defp told(_open_or_whole), do: :ok

  defp let_go(%{state: :parts}), do: :ok

  defp let_go(item) do
    BotItem
    |> Ash.Query.filter(parent_id == ^item.id and is_nil(ended_at))
    |> Ash.read!(tenant: item.site_id, authorize?: false)
    |> Enum.each(&AshOban.run_trigger(&1, :left_over, tenant: item.site_id))
  end
end
