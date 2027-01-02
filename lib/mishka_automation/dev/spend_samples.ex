# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Dev.SpendSamples do
  @moduledoc """
  The dev seed's month of spend (#257), run after `MishkaAutomation.Dev.Samples` makes its
  workflows: for each of the site's first six workflows, two model calls and one tool call on
  each of the last 30 days, written through `MishkaAutomation.Usage :record`
  (`MishkaAutomation.Dev.Generator.usage/1`), so their day lines (`MishkaAutomation.UsageDay`) are
  kept the way a run keeps them; each counts against the workflow's owner. The first three made one
  long call this month too, so their budgets read the same on its first day as on its last. Then the site's
  budgets, set by the master: $600 a month and $20 a day, and $40 a month for each of those
  workflows' owners, so People shows a person's spend against their limit; and a budget for the
  first three workflows, set from what each spent this month so Trust and budgets shows a row On
  track, one Near limit and one Held (#267), and $50 a month for the first one's project.

  A call's key names its workflow, day and place, and a budget its scope and period, so the seed
  runs again and adds nothing.
  """

  require Ash.Query

  alias MishkaAutomation.{Budget, Usage, Workflow}
  alias MishkaAutomation.Dev.Generator
  alias MishkaCmsCore.Accounts.User

  @days 30
  @workflows 6
  @calls [
    {:model, "anthropic", "claude-sonnet-4-5", "default", 2_400, 600},
    {:model, "openai", "gpt-5-mini", "fast_cheap", 1_200, 300},
    {:tool, nil, nil, nil, 0, 0}
  ]
  @long {:model, "anthropic", "claude-sonnet-4-5", "default", 500_000, 33_000}
  @long_cost Decimal.new("2.00")
  # Twice what it spent (On track), a little over it (Near limit) and under it (Held).
  @shares [Decimal.new("2"), Decimal.new("1.15"), Decimal.new("0.9")]
  @project_cap 50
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
    written = write_missing(site_id, calls(workflows, today))

    budgets(site_id, master)
    person_budgets(site_id, master, workflows)
    row_budgets(site_id, master, workflows)
    written
  end

  defp workflows(site_id) do
    Workflow
    |> Ash.Query.select([:id, :project_id, :owner_id])
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.Query.limit(@workflows)
    |> Ash.read!(tenant: site_id, authorize?: false)
  end

  # Every call of the month, each as its key names it.
  defp calls(workflows, today) do
    daily =
      for workflow <- workflows,
          back <- 0..(@days - 1),
          {call, place} <- Enum.with_index(@calls),
          do: daily(workflow, Date.add(today, -back), call, place)

    daily ++
      for({workflow, _share} <- Enum.zip(workflows, @shares), do: long(workflow, today))
  end

  defp daily(workflow, day, call, place) do
    weight = rem(:erlang.phash2({workflow.id, day, place}), 5) + 1
    cost = Decimal.mult(Decimal.new("0.0125"), weight)
    entry(workflow, "#{day}:#{place}", call, day: day, weight: weight, cost: cost)
  end

  defp long(workflow, today) do
    month = Calendar.strftime(today, "%Y-%m")
    entry(workflow, "#{month}:long", @long, day: today, weight: 1, cost: @long_cost)
  end

  defp entry(workflow, key, {kind, provider, model, job, tokens_in, tokens_out}, spent) do
    [
      key: "sample:#{workflow.id}:#{key}",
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
      day: spent[:day],
      tokens_in: tokens_in * spent[:weight],
      tokens_out: tokens_out * spent[:weight],
      cost: spent[:cost],
      cost_from: if(kind == :tool, do: :provider, else: :price_list)
    ]
  end

  # Writes the calls whose keys the site does not hold yet, in one transaction, not one each.
  defp write_missing(site_id, calls) do
    keys = Enum.map(calls, & &1[:key])

    there =
      Usage
      |> Ash.Query.filter(key in ^keys)
      |> Ash.Query.select([:key])
      |> Ash.read!(tenant: site_id, authorize?: false, page: false)
      |> MapSet.new(& &1.key)

    missing = Enum.reject(calls, &MapSet.member?(there, &1[:key]))

    {:ok, written} =
      Ash.transact(Usage, fn ->
        Enum.each(missing, &keep(site_id, &1))
        length(missing)
      end)

    written
  end

  defp keep(site_id, call),
    do: (call ++ [tenant: site_id]) |> Generator.usage() |> Generator.generate()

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

  defp row_budgets(site_id, master, workflows) do
    there =
      Budget
      |> Ash.Query.filter(scope in [:workflow, :project] and period == :month)
      |> Ash.read!(tenant: site_id, authorize?: false)
      |> MapSet.new(& &1.scope_id)

    workflows
    |> Enum.zip(@shares)
    |> Enum.reject(fn {workflow, _share} -> MapSet.member?(there, workflow.id) end)
    |> Enum.each(fn {workflow, share} ->
      cap =
        site_id
        |> MishkaAutomation.Spend.spent({:workflow, workflow.id}, :month)
        |> Decimal.mult(share)
        |> Decimal.round(2, :up)
        |> Decimal.max(1)

      budget!(site_id, master, :workflow, workflow.id, cap)
    end)

    case workflows do
      [%{project_id: project_id} | _rest] when is_binary(project_id) ->
        if not MapSet.member?(there, project_id),
          do: budget!(site_id, master, :project, project_id, Decimal.new(@project_cap))

      _none ->
        :ok
    end
  end

  defp budget!(site_id, master, scope, scope_id, cap) do
    [scope: scope, scope_id: scope_id, period: :month, cap: cap, actor: master, tenant: site_id]
    |> Generator.budget()
    |> Generator.generate()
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
