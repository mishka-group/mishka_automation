# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Notifiers.AskBotEvals do
  @moduledoc """
  Asks the suites of a bot for a run (`MishkaAutomation.AI.Evals.Bot`, #335) after what it thinks with changed: its job,
  words, tone, model, level, skills or memories, the team it is in, one of its tools with its policy, or a rule it or its team
  keeps. A colour or a new owner asks for none. It is told after the commit; one read of the suites, and one of the
  bots for a rule of a team (`MishkaAutomation.Evals.AfterChange.things/3`).
  """

  use Ash.Notifier

  require Ash.Query

  alias Ash.Notifier.Notification
  alias MishkaAutomation.{Bot, BotRule, BotTool}
  alias MishkaAutomation.Evals.AfterChange

  @subject "automation.bot"
  @thinks_with [
    :name,
    :job,
    :words,
    :persona,
    :model_id,
    :fallback_id,
    :level,
    :skills,
    :memories,
    :team_id
  ]

  @impl true
  def notify(%Notification{resource: Bot, action: %{type: :update}} = told) do
    if Enum.any?(@thinks_with, &Ash.Changeset.changing_attribute?(told.changeset, &1)),
      do: ask([told.data.id], told.data.site_id),
      else: :ok
  end

  # The tools a bot is made with are its first: it has no suite yet.
  def notify(%Notification{resource: BotTool, action: %{name: :made_with}}), do: :ok

  def notify(%Notification{resource: BotTool, data: tool}), do: ask([tool.bot_id], tool.site_id)

  def notify(%Notification{resource: BotRule, data: %{team_id: nil} = rule}),
    do: ask([rule.bot_id], rule.site_id)

  def notify(%Notification{resource: BotRule, data: rule}),
    do: rule |> team() |> ask(rule.site_id)

  def notify(_other), do: :ok

  defp team(%{team_id: team_id, site_id: site_id}) do
    Bot
    |> Ash.Query.filter(team_id == ^team_id and is_nil(archived_at))
    |> Ash.Query.select([:id])
    |> Ash.read!(tenant: site_id, authorize?: false, page: false)
    |> Enum.map(& &1.id)
  end

  defp ask(bots, site_id), do: AfterChange.things(site_id, @subject, bots)
end
