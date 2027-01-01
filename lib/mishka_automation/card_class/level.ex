# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.CardClass.Level do
  @moduledoc """
  The core card class `level`: a workflow asks to go up a level (`MishkaAutomation.Resources.Changes.AskLevel`
  names it). It claims no step's card: only a request to go up is of this class.
  """
  use MishkaAutomation.CardClass,
    key: "level",
    label: "Asks to go up",
    summary: "A workflow asks for more freedom, with its run numbers.",
    tone: :indigo,
    confirm: %{title: "Raise its level?", ok: "Raise it"}

  @impl true
  def claims?(_facts), do: false
end
