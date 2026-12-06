# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.CardClass.Pub do
  @moduledoc "The core card class `pub`: what follows makes something public."
  use MishkaAutomation.CardClass,
    key: "pub",
    label: "Public change",
    summary: "Makes something public.",
    tone: :amber,
    confirm: %{title: "Approve and make it public?", ok: "Yes, publish"}

  @impl true
  def claims?(%{after: after_steps}), do: Enum.any?(after_steps, &Map.get(&1, :publishes, false))
  def claims?(_facts), do: false
end
