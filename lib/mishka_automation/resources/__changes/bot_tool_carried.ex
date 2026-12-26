# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BotToolCarried do
  @moduledoc """
  A tool given to a bot, changed or taken away is carried, in the same transaction, to what the bot's account
  holds and to the workflow it runs as (`MishkaAutomation.Bots.Body.uses/3`). The bot is locked first, so of
  two changes at once the second one carries both.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Bots.{Body, Wakes}

  @impl true
  def change(changeset, _opts, context) do
    changeset
    |> Changeset.before_action(&locked/1, prepend?: true)
    |> Changeset.after_action(fn _changeset, tool ->
      with {:ok, _workflow} <- Body.uses(tool.bot_id, tool.site_id, context.actor),
           do: {:ok, tool}
    end)
  end

  defp locked(changeset) do
    bot_id = Changeset.get_attribute(changeset, :bot_id)
    _bot = Wakes.locked(%{bot_id: bot_id, site_id: changeset.tenant || changeset.to_tenant})
    changeset
  end
end
