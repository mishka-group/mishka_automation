# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BotBack do
  @moduledoc """
  A restored `MishkaAutomation.Bot`'s account holds again what the bot's tools need, in the same
  transaction, and only what the person who restores it may give
  (`MishkaAutomation.Bots.Tools.beyond/3`). The hub's keys that were revoked stay so.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Bots.{Account, Body, Tools}

  @impl true
  def change(changeset, _opts, context) do
    names = Body.tools(changeset.data) |> Enum.map(& &1.name)

    case Tools.beyond(names, context.actor, changeset.data.site_id) do
      [] ->
        Changeset.after_action(changeset, &opened/2)

      _beyond ->
        Changeset.add_error(changeset,
          field: :base,
          message: gettext("It has a tool you may not use yourself, so you cannot bring it back.")
        )
    end
  end

  defp opened(_changeset, bot) do
    needs = bot |> Body.offered() |> Enum.map(& &1.name) |> Tools.permissions()
    with :ok <- Account.open(bot.account_id, bot.site_id, needs), do: {:ok, bot}
  end
end
