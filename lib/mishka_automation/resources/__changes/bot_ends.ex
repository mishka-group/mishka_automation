# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BotEnds do
  @moduledoc """
  What ends with an archived `MishkaAutomation.Bot`, in its own transaction, so either all of it does or
  nothing: what its account holds, and the hub's keys and agent sign-ins that act as it
  (`MishkaAutomation.Bots.Account.close/3`).
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Bots.Account
  alias MishkaAutomation.Resources.Changes.HubLeaveEditors

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Ash.Changeset.after_action(&ended/2)
    |> HubLeaveEditors.after_commit()
  end

  defp ended(_changeset, bot) do
    with {:ok, clients} <-
           Account.close(bot.account_id, bot.site_id, gettext("Its bot was archived.")),
         do: {:ok, HubLeaveEditors.revoked(bot, clients)}
  end
end
