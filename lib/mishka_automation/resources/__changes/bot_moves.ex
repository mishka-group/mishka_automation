# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BotMoves do
  @moduledoc """
  Carries a pause, a return or the end of a `MishkaAutomation.Bot` to the workflow it runs as, in the same
  transaction (`MishkaAutomation.Bots.Body.move/3`, `stand/2`), so a wake that waits its turn waits with a paused bot
  and is cancelled with an archived one, whose mailbox ends (`MishkaAutomation.Bots.Wakes.closed/1`). A bot that is on again, in no team that is held, then takes what waits for it
  (`MishkaAutomation.Bots.Wakes.again/1`).

      change {BotMoves, to: :pause}
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Bots.{Body, Wakes}

  @impl true
  def change(changeset, opts, context) do
    Ash.Changeset.after_action(changeset, fn _changeset, bot ->
      with {:ok, stands} <- moved(opts[:to], bot, context.actor) do
        mailbox(stands, bot)
        {:ok, bot}
      end
    end)
  end

  defp moved(to, bot, person) when to in [:pause, :resume], do: Body.stand(bot, person)
  defp moved(to, bot, person), do: Body.move(bot, to, person)

  defp mailbox(:on, bot), do: Wakes.again(bot)
  defp mailbox(:off, _bot), do: :ok
  defp mailbox(_archived, bot), do: Wakes.closed(bot)
end
