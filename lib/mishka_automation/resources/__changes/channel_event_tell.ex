# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ChannelEventTell do
  @moduledoc """
  The job of an event a chat told (`MishkaAutomation.ChannelEvent`, `:tell`):
  `MishkaAutomation.Channels.Inbox.tell/1` in no transaction of its own, since who takes the event
  may start a run, and the row it answers.
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Channels.Inbox

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Ash.Changeset.after_action(fn _changeset, event -> {:ok, Inbox.tell(event)} end)
  end
end
