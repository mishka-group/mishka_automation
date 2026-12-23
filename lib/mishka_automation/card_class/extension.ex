# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.CardClass.Extension do
  @moduledoc """
  The core card class `extension`: an extension asks a person
  (`MishkaAutomation.API.ask_person/1`, #45). It claims no step's card: only an extension opens one.
  """
  use MishkaAutomation.CardClass,
    key: "extension",
    label: "An extension asks",
    summary: "An extension asks a person before it goes on.",
    tone: :amber

  @impl true
  def claims?(_facts), do: false
end
