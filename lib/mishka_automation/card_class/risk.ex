# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.CardClass.Risk do
  @moduledoc """
  The core card class `risk`: what follows cannot be taken back, or falls in a risk class
  (`MishkaAutomation.RiskClass`).
  """
  use MishkaAutomation.CardClass,
    key: "risk",
    label: "Risky action",
    summary: "A payment or another action that asks at every level.",
    tone: :rose,
    confirm: %{title: "Approve this risky action?", ok: "Yes, do it"}

  @impl true
  def claims?(%{after: after_steps}),
    do:
      MishkaAutomation.CardClass.effect_in?(after_steps, [:permanent]) or
        Enum.any?(after_steps, &is_binary(Map.get(&1, :risk_class)))

  def claims?(_facts), do: false
end
