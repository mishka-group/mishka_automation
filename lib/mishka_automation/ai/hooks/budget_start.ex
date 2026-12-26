# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Hooks.BudgetStart do
  @moduledoc """
  A run of a workflow whose budget is spent is not started (#272): a plugin on
  `"automation:run:before_start"`. It reads the budgets the run's calls would count against (the
  site's, the project's, the workflow's, and the person's for a run started by hand; for a bot's wake its
  team's and its owner's), each with
  what it spent in its period, in **one query** (`MishkaAutomation.Spend.standing/1`). When one is
  at its cap, `refuse` is the budget gate's own sentence ("Held: this workflow's budget of the month
  is spent."), which a manual start answers and a trigger's skip keeps as its note.

  Whoever is told of a held budget hears it from a refused start too, once in its period
  (`MishkaAutomation.Spend.Told`): in a task of its own, since the refused start's transaction is
  rolled back.

  No query, and no refusal, for:

    * a sandbox run;
    * a workflow whose live version has no AI step (a step type of the kind `:ai`): it spends
      nothing on models, so a held budget is not its business.

  It takes no lock and reads no call in flight: `MishkaAutomation.AI.Hooks.BudgetGate` decides
  each call, and this only saves a run that would stop at its first one.
  """

  use MishkaInstaller.Event.Hook, event: "automation:run:before_start", initial: %{priority: 10}

  alias MishkaAutomation.{Plugins, Spend}
  alias MishkaAutomation.Settings.Installed
  alias MishkaAutomation.Spend.{Gate, Subject, Told}

  @tasks MishkaCmsCore.Runtime.TaskSupervisor

  @impl true
  def call(%{refuse: refuse} = data) when is_binary(refuse) and refuse != "", do: {:reply, data}
  def call(%{sandbox: true} = data), do: {:reply, data}

  def call(%{workflow: %{live_version: %{definition: definition}} = workflow} = data) do
    with true <- Installed.budget_on?(workflow.site_id),
         true <- thinks?(definition),
         budgets = standing(workflow, data),
         %{} = budget <- held(budgets) do
      budgets |> Told.untold() |> tell()
      {:reply, :halt, %{data | refuse: Gate.said(budget)}}
    else
      _goes -> {:reply, data}
    end
  end

  def call(data), do: {:reply, data}

  defp thinks?(definition) do
    types = for %{"type" => type} <- List.wrap(definition["steps"]), uniq: true, do: type
    types != [] and Enum.any?(Plugins.all(:step_types), &thinking?(Plugins.values(&1), types))
  end

  defp thinking?(%{kind: :ai, key: key}, types), do: key in types
  defp thinking?(_step_type, _types), do: false

  defp standing(workflow, data),
    do:
      %{
        site_id: workflow.site_id,
        project_id: workflow.project_id,
        workflow_id: workflow.id,
        person_id: person(data)
      }
      |> Map.merge(of_bot(workflow))
      |> Spend.standing()

  # The workflow a bot runs as spends for its team and whoever answers for the bot too.
  defp of_bot(%{bot_id: id} = workflow) when is_binary(id),
    do:
      workflow.site_id |> Subject.of(workflow.id) |> Map.take([:project_id, :team_id, :person_id])

  defp of_bot(_workflow), do: %{}

  # Of several held at once, the one the gate would name.
  defp held(budgets) do
    budgets
    |> Enum.map(&%{budget: &1, spent: &1.spent})
    |> Gate.decide(Decimal.new(0), [])
    |> case do
      {:stop, %{budget: budget}} -> budget
      _goes -> nil
    end
  end

  defp tell([]), do: :ok

  defp tell(budgets) do
    {:ok, _task} = Task.Supervisor.start_child(@tasks, fn -> Told.held(budgets) end)
    :ok
  end

  defp person(%{started_by_kind: :person, actor: %{id: id}}), do: id
  defp person(_data), do: nil
end
