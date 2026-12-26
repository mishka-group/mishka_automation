# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ChannelDeliverySend do
  @moduledoc """
  The job of one message to a room (`MishkaAutomation.ChannelDelivery`, `:send`):
  `MishkaAutomation.Channels.Outbox.send/1`, in no transaction, since a platform is asked. A message
  that has to wait puts its own job back for that time (`AshOban.Errors.SnoozeJob`).
  """

  use Ash.Resource.Change

  alias AshOban.Errors.SnoozeJob
  alias MishkaAutomation.Channels.Outbox

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Ash.Changeset.after_action(fn _changeset, delivery ->
      case Outbox.send(delivery) do
        {:ok, ended} -> {:ok, ended}
        {:wait, seconds} -> {:error, SnoozeJob.exception(snooze_for: seconds)}
      end
    end)
  end
end
