# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.Subject do
  @moduledoc """
  Whose budgets a call of a workflow counts against, besides the site's and the workflow's own
  (`MishkaAutomation.Spend.applies/2`): its project's, and for the workflow a bot runs as
  (`MishkaAutomation.Bots.Body`) also the bot's team's and those of the person who answers for the bot.
  A team that has a project of its own spends in that one.
  """

  import Ash.Expr, only: [expr: 1]

  alias MishkaAutomation.Workflow

  require Ash.Query

  @typedoc "What a workflow's calls count against; `person_id` only for a bot's."
  @type t :: %{
          project_id: String.t() | nil,
          bot_id: String.t() | nil,
          team_id: String.t() | nil,
          person_id: String.t() | nil
        }

  @none %{project_id: nil, bot_id: nil, team_id: nil, person_id: nil}

  @doc "What the calls of the workflow `workflow_id` of `site_id` count against: one read, none without a workflow."
  @spec of(String.t() | nil, String.t() | nil) :: t()
  def of(site_id, workflow_id) when is_binary(site_id) and is_binary(workflow_id) do
    Workflow
    |> Ash.Query.filter(id == ^workflow_id)
    |> Ash.Query.select([:project_id, :bot_id])
    |> Ash.Query.calculate(:team_id, :uuid, expr(bot.team_id))
    |> Ash.Query.calculate(:person_id, :uuid, expr(bot.owner_id))
    |> Ash.Query.calculate(:team_project_id, :uuid, expr(bot.team.project_id))
    |> Ash.read_one(tenant: site_id, authorize?: false)
    |> case do
      {:ok, %{calculations: found} = workflow} ->
        %{
          project_id: found.team_project_id || workflow.project_id,
          bot_id: workflow.bot_id,
          team_id: found.team_id,
          person_id: found.person_id
        }

      _none ->
        @none
    end
  end

  def of(_site_id, _workflow_id), do: @none

  @doc """
  The person a call counts against: whoever answers for the bot that makes it, else whoever started
  its run by hand. A trial of an eval suite is the site's own.
  """
  @spec person(map()) :: String.t() | nil
  def person(%{trial?: true}), do: nil
  def person(%{person_id: id}) when is_binary(id), do: id
  def person(%{started_by_kind: :person, actor_id: id}), do: id
  def person(_request), do: nil
end
