# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.CardClass.Ask do
  @moduledoc "The core card class `ask`: a question to a person, with options to pick from."
  use MishkaAutomation.CardClass,
    key: "ask",
    label: "Question",
    summary: "Asks a person to pick an answer.",
    tone: :grey

  @impl true
  def claims?(%{step: %{type: "question"}}), do: true
  def claims?(_facts), do: false
end
