# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.CardClass.Alert do
  @moduledoc """
  The core card class `alert`: an alert of the Control room that tells its people with a decision
  card (`MishkaAutomation.Alert.Deliver`). It claims no step's card: only an alert opens one.
  """
  use MishkaAutomation.CardClass,
    key: "alert",
    label: "Alert",
    summary: "The run log went over an alert's line.",
    tone: :rose

  @impl true
  def claims?(_facts), do: false
end
