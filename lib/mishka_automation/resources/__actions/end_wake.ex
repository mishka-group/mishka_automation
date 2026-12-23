# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.EndWake do
  @moduledoc """
  `MishkaAutomation.BotItem`'s `:end_wake` (a run ended, `:run_ended`, delivered by `AshOban.Signals`
  after commit): the item the run was woken for ends as the run did
  (`MishkaAutomation.Bots.Wakes.settle/1`). One read for every run that ends, by the partial index on
  `run_id`.
  """

  use Ash.Resource.Actions.Implementation

  alias MishkaAutomation.BotItem
  alias MishkaAutomation.Bots.Wakes

  @impl true
  def run(%{arguments: %{signal: %{run_id: run_id}}, tenant: site_id}, _opts, _context)
      when is_binary(run_id) and is_binary(site_id) do
    with %{state: :taken} = item <- BotItem.of_run(run_id, site_id),
         {:error, error} <- Wakes.settle(item) do
      {:error, error}
    else
      _ended_or_none -> :ok
    end
  end

  def run(_input, _opts, _context), do: :ok
end
