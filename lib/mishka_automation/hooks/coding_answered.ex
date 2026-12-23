# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.CodingAnswered do
  @moduledoc """
  Brings a person's answer in Decisions back to the coding agent that asked
  (`MishkaAutomation.Coding.Tasks.Ask`, #40), on `"automation:decision:answered"`, and says so on
  the card. Every other card passes.
  """

  use MishkaInstaller.Event.Hook,
    event: "automation:decision:answered",
    initial: %{priority: 60}

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{API, Coding}
  alias MishkaAutomation.Coding.Tasks.Ask

  @impl true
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
