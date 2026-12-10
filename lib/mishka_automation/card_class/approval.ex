# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.CardClass.Approval do
  @moduledoc """
  The core card class `approval`: a person approves a step the workflow put there, and what
  follows stays on the site. It claims no card itself: it is the class of every card no other
  class claims (`MishkaAutomation.CardClass.classify/2`), and of a card whose class is not known.
  """
  use MishkaAutomation.CardClass,
    key: "approval",
    label: "Approval",
    summary: "A person approves a step the workflow put here.",
    tone: :grey

  @impl true
  def claims?(_facts), do: false
end
