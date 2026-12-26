# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Discord.SendStep do
  @moduledoc """
  The step type "Send a Discord message" (#17), the one Discord brings with it
  (`MishkaAutomation.Channels.PostStep`).
  """

  use MishkaAutomation.Channels.PostStep,
    platform: MishkaAutomation.Channels.Discord,
    key: "discord.send_message",
    label: "Send a Discord message",
    summary: "Writes in a channel of your server, with a button that opens a page."
end
