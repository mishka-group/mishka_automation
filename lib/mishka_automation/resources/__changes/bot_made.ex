# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BotMade do
  @moduledoc """
  What a new `MishkaAutomation.Bot` is made with, in its own transaction: its account
  (`MishkaAutomation.Bots.Account.make/4`), holding what its tools need, and the person who answers for
  it, its maker when none is given.

  Refused when a tool is not one a bot may have or not one its maker may use
  (`MishkaAutomation.Resources.Changes.BotIs.checked/2`).
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Bots.{Account, Tools}
  alias MishkaAutomation.Resources.Changes.BotIs

  @impl true
  def change(changeset, _opts, context) do
    changeset
    |> owned(context.actor)
    |> BotIs.checked(context.actor)
    |> Changeset.before_action(&accounted/1, prepend?: true)
  end

  defp owned(changeset, actor) do
    case Changeset.get_attribute(changeset, :owner_id) do
      nil -> Changeset.force_change_attribute(changeset, :owner_id, actor && actor.id)
      _given -> changeset
    end
  end

  defp accounted(changeset) do
    id = Changeset.get_attribute(changeset, :id)
    name = Changeset.get_attribute(changeset, :name)
    tools = Changeset.get_attribute(changeset, :tools)

    case Account.make(id, name, changeset.tenant, Tools.permissions(tools)) do
      {:ok, account} -> Changeset.force_change_attribute(changeset, :account_id, account.id)
      {:error, error} -> Changeset.add_error(changeset, error)
    end
  end
end
