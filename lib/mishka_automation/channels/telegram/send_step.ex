# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Telegram.SendStep do
  @moduledoc """
  The step type "Send a Telegram message" (#17), the one Telegram brings with it
  (`MishkaAutomation.Channels.PostStep`).
  """

  use MishkaAutomation.Channels.PostStep,
    platform: MishkaAutomation.Channels.Telegram,
    key: "telegram.send_message",
    label: "Send a Telegram message",
    summary: "Writes in a room of your bot on Telegram, with a button that opens a page."
end
