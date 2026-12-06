# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.CardClass.Out do
  @moduledoc "The core card class `out`: what follows reaches another system."
  use MishkaAutomation.CardClass,
    key: "out",
    label: "Outside action",
    summary: "Does something outside the site.",
    tone: :indigo

  @impl true
  def claims?(%{after: after_steps}),
    do: MishkaAutomation.CardClass.effect_in?(after_steps, [:outside])

  def claims?(_facts), do: false
end
