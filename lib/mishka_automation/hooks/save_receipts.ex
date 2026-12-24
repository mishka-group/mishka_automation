# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.SaveReceipts do
  @moduledoc """
  Automation's plugin on the core's `"agent:receipt:finished"` event
  (`MishkaCmsCore.Agent.Receipts.finished_event/0`): it hands the public receipt to the node's
  writer (`MishkaAutomation.Receipts.Writer.hand_over/3`) and answers the payload as it came. It
  reads nothing and waits for nothing; the core runs it in a task after the operation returned,
  once when the receipt is stored and again for each late stage (`trigger: :late`), each time with
  the whole receipt, which the writer merges into the older copy.

  Stopping it in the installer stops saving receipts; the core then starts no task for the event
  when no other plugin listens on it.
  """

  use MishkaInstaller.Event.Hook, event: "agent:receipt:finished", initial: %{priority: 50}

  alias MishkaAutomation.Receipts.Writer

  @impl true
  def call(%{receipt: receipt} = payload) when is_map(receipt) do
    copy = if payload[:trigger] == :late, do: :late, else: :first
    Writer.hand_over(receipt, Writer, copy)
    {:reply, payload}
  end

  def call(payload), do: {:reply, payload}
end
