# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Dev.SpendSamples do
  @moduledoc """
  The dev seed's month of spend (#257), run after `MishkaAutomation.Dev.Samples` makes its
  workflows: for each of the site's first six workflows, two model calls and one tool call on
  each of the last 30 days, written through `MishkaAutomation.Usage :record`
  (`MishkaAutomation.Dev.Generator.usage/1`), so their day lines (`MishkaAutomation.UsageDay`) are
  kept the way a run keeps them; each counts against the workflow's owner. Then the site's
  budgets, set by the master: $600 a month and $20 a day, and $40 a month for each of those
  workflows' owners, so People shows a person's spend against their limit.

  A call's key names its workflow, day and place, and a budget its scope and period, so the seed
  runs again and adds nothing.
  """

  require Ash.Query

  alias MishkaAutomation.{Budget, Workflow}
  alias MishkaAutomation.Dev.Generator
  alias MishkaCmsCore.Accounts.User

  @days 30
  @workflows 6
  @calls [
    {:model, "anthropic", "claude-sonnet-4-5", "default", 2_400, 600},
    {:model, "openai", "gpt-5-mini", "fast_cheap", 1_200, 300},
    {:tool, nil, nil, nil, 0, 0}
  ]
  @budgets [{:month, 600}, {:day, 20}]
  @person_cap 40

  @doc """
  Seeds the month of spend and the site's budgets on `site_id`, the budgets as `master`; answers
  how many calls it wrote (none on a second run).
  """
  @spec seed(String.t(), map()) :: non_neg_integer()
  def seed(site_id, master) do
    today = MishkaAutomation.Spend.today(site_id)

    workflows = workflows(site_id)

    written =
      for workflow <- workflows,
          back <- 0..(@days - 1),
          {call, place} <- Enum.with_index(@calls),
          reduce: 0 do
        count -> count + write(site_id, workflow, Date.add(today, -back), call, place)
      end

    budgets(site_id, master)
    person_budgets(site_id, master, workflows)
    written
  end

  defp workflows(site_id) do
    Workflow
    |> Ash.Query.select([:id, :project_id, :owner_id])
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.Query.limit(@workflows)
    |> Ash.read!(tenant: site_id, authorize?: false)
  end

  defp write(site_id, workflow, day, {kind, provider, model, job, tokens_in, tokens_out}, place) do
    weight = rem(:erlang.phash2({workflow.id, day, place}), 5) + 1

    [
      key: "sample:#{workflow.id}:#{day}:#{place}",
      workflow_id: workflow.id,
      project_id: workflow.project_id,
      started_by_id: workflow.owner_id,
      started_by_kind: :person,
      person_id: workflow.owner_id,
      kind: kind,
      provider: provider,
      model: model,
      job: job,
      tool: if(kind == :tool, do: "web.fetch"),
      day: day,
      tokens_in: tokens_in * weight,
      tokens_out: tokens_out * weight,
      cost: Decimal.mult(Decimal.new("0.0125"), weight),
      cost_from: if(kind == :tool, do: :provider, else: :price_list),
      tenant: site_id
    ]
    |> Generator.usage()
    |> Generator.generate()
    |> Ash.Resource.get_metadata(:upsert_action)
    |> case do
      :update -> 0
      _inserted -> 1
    end
  end

  defp budgets(site_id, master) do
    there =
      Budget
      |> Ash.Query.filter(scope == :site)
      |> Ash.read!(tenant: site_id, authorize?: false)
      |> MapSet.new(& &1.period)

    for {period, cap} <- @budgets, not MapSet.member?(there, period) do
      [period: period, cap: Decimal.new(cap), actor: master, tenant: site_id]
      |> Generator.budget()
      |> Generator.generate()
    end
  end

  defp person_budgets(site_id, master, workflows) do
    there =
      Budget
      |> Ash.Query.filter(scope == :person and period == :month)
      |> Ash.read!(tenant: site_id, authorize?: false)
      |> MapSet.new(& &1.scope_id)

    owners = workflows |> Enum.map(& &1.owner_id) |> Enum.reject(&(is_nil(&1) or &1 in there))

    for owner <- members(site_id, owners) do
      [
        scope: :person,
        scope_id: owner,
        period: :month,
        cap: Decimal.new(@person_cap),
        actor: master,
        tenant: site_id
      ]
      |> Generator.budget()
      |> Generator.generate()
    end
  end

  defp members(_site_id, []), do: []

  defp members(site_id, ids) do
    User
    |> Ash.Query.filter(id in ^Enum.uniq(ids) and site_id == ^site_id)
    |> Ash.Query.select([:id])
    |> Ash.read!(authorize?: false, tenant: nil)
    |> Enum.map(& &1.id)
  end
end
