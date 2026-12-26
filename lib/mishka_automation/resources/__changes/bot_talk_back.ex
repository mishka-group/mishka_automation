# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BotTalkBack do
  @moduledoc """
  A talk that ends as a person's (`MishkaAutomation.BotTalk`) is its bot's again: what still waits for a person
  in it goes to the bot, in the same transaction (`MishkaAutomation.Bots.Mail.back/1`).
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Bots.Mail

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, talk ->
      Mail.back(talk)
      {:ok, talk}
    end)
  end
end
