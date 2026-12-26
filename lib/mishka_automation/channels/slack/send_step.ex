# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Slack.SendStep do
  @moduledoc """
  The step type "Send a Slack message" (#17), the one Slack brings with it
  (`MishkaAutomation.Channels.PostStep`).
  """

  use MishkaAutomation.Channels.PostStep,
    platform: MishkaAutomation.Channels.Slack,
    key: "slack.send_message",
    label: "Send a Slack message",
    summary: "Writes in a channel of your workspace, with a button that opens a page."
end
