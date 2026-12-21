# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.CardClass.Cap do
  @moduledoc """
  The core card class `cap`: a budget or a model provider reached its cap and asks for a higher one
  (`MishkaAutomation.Spend.CapCard`, #272). It claims no step's card: only the budget gate opens
  one.
  """
  use MishkaAutomation.CardClass,
    key: "cap",
    label: "Raise a cap",
    summary: "A cap is reached, and model calls stop until it is raised.",
    tone: :amber

  @impl true
  def claims?(_facts), do: false
end
