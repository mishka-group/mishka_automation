# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BotItemSays do
  @moduledoc """
  Tells the chat a `MishkaAutomation.BotItem` came from how it ended (`MishkaAutomation.Bots.Chat.ended/2`), in the
  transaction that ends it. `by: :person` is what a person sent, wrote or closed: they are refused with the reason
  when nothing goes out there. Without it the bot's answer goes out when the action's argument `alone?` says
  that it may, and else only a fixed sentence.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Bots.Chat

  @impl true
  def change(changeset, opts, _context) do
    Changeset.after_action(changeset, fn changeset, item ->
      case Chat.ended(item, by(changeset, opts[:by]), said(changeset)) do
        :ok -> {:ok, item}
        {:error, why} -> {:error, field: :base, message: why}
      end
    end)
  end

  # What a person says as they close it; without it a fixed sentence says that they did.
  defp said(changeset), do: Changeset.get_argument(changeset, :say)

  # A person may close an item without a word to whoever wrote it.
  defp by(changeset, :person),
    do: if(Changeset.get_argument(changeset, :tell) == false, do: :nobody, else: :person)

  defp by(changeset, nil),
    do: if(Changeset.get_argument(changeset, :alone?), do: :bot, else: :nobody)
end
