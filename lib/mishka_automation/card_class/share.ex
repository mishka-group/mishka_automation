# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.CardClass.Share do
  @moduledoc """
  The core card class `share`: a note of Knowledge asks to be shared wider
  (`MishkaAutomation.Knowledge.ShareCard`, #235). It claims no step's card: only a share request
  opens one.
  """
  use MishkaAutomation.CardClass,
    key: "share",
    label: "Share a note",
    summary: "A note asks to reach more runs.",
    tone: :amber

  @impl true
  def claims?(_facts), do: false
end
