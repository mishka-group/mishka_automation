# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.CodingAnswered do
  @moduledoc """
  Brings a person's answer in Decisions back to the coding agent that asked
  (`MishkaAutomation.Coding.Tasks.Ask`, #40), on `"automation:decision:answered"`, and says so on
  the card. A pull request that a person refused stops its coding task
  (`MishkaAutomation.Coding.Opening`). Every other card passes.
  """

  use MishkaInstaller.Event.Hook,
    event: "automation:decision:answered",
    initial: %{priority: 60}

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{API, Coding}
  alias MishkaAutomation.Coding.Opening
  alias MishkaAutomation.Coding.Tasks.Ask

  @impl true
  def call(%{card: %{purpose: purpose} = card, actor: actor} = data)
      when purpose in [:level_gate, :review] do
    case Opening.refused(card, actor) do
      :ok ->
        {:reply, %{data | said: gettext("Its coding task was stopped, and nothing is pushed")}}

      :none ->
        {:reply, data}
    end
  end

  def call(%{site_id: site_id, actor: actor} = data) do
    with {:ok, answer} <- API.answer(Coding.plugin(), data),
         :ok <- Ask.answered(site_id, answer, actor) do
      {:reply, %{data | said: gettext("Its agent reads it at its next call")}}
    else
      _other -> {:reply, data}
    end
  end

  def call(data), do: {:reply, data}
end
