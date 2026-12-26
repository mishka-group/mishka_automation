# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BotAsksUp do
  @moduledoc """
  Asks one person who may raise levels to raise a `MishkaAutomation.Bot` or a `MishkaAutomation.BotTeam` one level
  (`MishkaAutomation.Bots.Levels.ask/4`): a card in Decisions with the evidence of its wakes. The bot itself never asks.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Bots.Levels

  @impl true
  def change(changeset, _opts, %{actor: person}) do
    Changeset.after_action(changeset, fn %{arguments: %{to_id: to_id, why: why}}, record ->
      with :ok <- Levels.ask(record, to_id, why, person), do: {:ok, record}
    end)
  end
end
