# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Dispatch.Told do
  @moduledoc """
  What a runner told of one attempt of a task (`MishkaAutomation.Coding.Report`), kept on the task
  (#24, ADR 0077): its new lines, its turns, the conversation and what it cost.

  All of it is the machine's claim. A task is never done by it: only what `tasks.submit` took and the checks of
  the site passed is. A report counts for the attempt it names, on the machine that has it. One that comes twice
  adds nothing: a line has its number, and the tokens are sums.

  The site prices the tokens again by its own list, or by the price a person typed for the model of the machine, for
  its spend (`MishkaAutomation.Spend`) and for the page.
  Against the limit of the task counts whichever is more, that or what the runner counted. The spend gets
  a row every 10 calls and at the end, of the step run the task works for, so the run counts it once. What a machine did not tell before its task went to another one is
  in neither.

  | The attempt ended | The task |
  |---|---|
  | `done` | goes on where it stands. One that is still at work is started again (`MishkaAutomation.Coding.Dispatch`) |
  | `failed` or `limit`, while its agent was to work | has failed, with the reason |
  | `failed` before its agent said a word | is given back: the fault is the machine's |
  | `stopped` | goes on where it stands |

  An attempt that goes on although the task reached its limit is ended by the site: the task has failed, and the
  answer holds the order to stop.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Coding.{Clean, Dispatch, Report, Tasks}
  alias MishkaAutomation.Coding.Dispatch.{Prices, Ready, Tried}
  alias MishkaAutomation.Coding.Step.Job
  alias MishkaAutomation.{CodingMachine, CodingTask, Shapes, Spend}

  @working [:claimed, :planning, :writing]
  @calls_a_row 10
  @kinds [:calls, :in, :out, :cache_read, :cache_write, :cache_write_hour]

  @doc "Keeps what `machine` says in `report`, and answers its orders: to stop, when it has the task no more."
  @spec report(CodingMachine.t(), Report.t()) :: [map()]
  def report(%{site_id: site_id} = machine, report) do
    {:ok, {:told, task}} =
      Ash.transact(CodingTask, fn ->
        {:told, machine |> locked(report) |> keep(machine, report)}
      end)

    if report.ended || has?(task, machine),
      do: [],
      else: [
        Dispatch.stop(%{task: report.task, attempt: report.attempt}, task || now(site_id, report))
      ]
  end

  defp has?(nil, _machine), do: false

  defp has?(task, machine),
    do: task.machine_id == machine.id and task.state in [:done | CodingTask.held()]

  defp now(site_id, report),
    do:
      Ash.get!(CodingTask, report.task,
        tenant: site_id,
        authorize?: false,
        not_found_error?: false
      )

  # The attempt the machine was sent, though the task may be over or free by now: what it cost, it cost.
  defp locked(machine, report) do
    CodingTask
    |> Ash.Query.filter(id == ^report.task and attempt == ^report.attempt)
    |> Ash.Query.lock(:for_update)
    |> Ash.read_one!(tenant: machine.site_id, authorize?: false)
  end

  defp keep(nil, _machine, _report), do: nil

  defp keep(task, machine, report) do
    tried = Tried.of(task)

    if tried.machine == machine.id and tried.attempt == report.attempt,
      do: task |> kept(tried, machine, report) |> ended(tried, report)
  end

  defp kept(task, tried, machine, report) do
    tokens = Enum.map(report.tokens, &Map.take(&1, [:model | @kinds]))
    price = priced(tokens, tried.model)
    lines = for line <- report.lines, line.number > tried.line, do: line

    new_tried = %{
      tried
      | over: tried.over or is_binary(report.ended),
        line: lines |> Enum.map(& &1.number) |> Enum.max(fn -> tried.line end),
        counted: Enum.max([tried.counted, report.spent || 0, Decimal.to_float(price)]),
        tokens: Shapes.to_data(tokens),
        kept: spent(task, tried, machine, tokens, report.ended),
        refused: Shapes.to_data(report.refused)
    }

    given = %{
      session: report.session || task.session,
      turn: max(task.turn, tried.turns + report.turn),
      cost: tried.cost |> Decimal.new() |> Decimal.add(price) |> Decimal.max(task.cost),
      tried: Tried.kept(new_tried),
      lines: Enum.map(lines, &%{&1 | text: Clean.text(&1.text)})
    }

    {:ok, told} =
      task
      |> Ash.Changeset.for_update(:told, given, tenant: task.site_id, authorize?: false)
      |> Ash.update()

    told
  end

  ## What it cost

  defp priced(tokens, model) do
    Enum.reduce(tokens, Decimal.new(0), fn one, sum ->
      one |> usage(model) |> Spend.price() |> Decimal.add(sum)
    end)
  end

  defp usage(one, model) do
    given = %{
      model: one.model,
      tokens_in: one.in,
      tokens_out: one.out,
      cache_read: one.cache_read,
      cache_write: one.cache_write,
      cache_write_hour: one.cache_write_hour
    }

    if one.model == model["name"],
      do:
        Map.merge(given, %{
          provider: model["provider"],
          model: model["id"],
          prices: Prices.listing(model)
        }),
      else: given
  end

  # The tokens the spend has now: a row for each model holds what came since the one before it.
  defp spent(task, tried, machine, tokens, ended) do
    for one <- tokens do
      before = Map.get(Map.new(tried.kept, &{&1["model"], &1}), one.model, %{})
      calls = one.calls - (before["calls"] || 0)

      if calls >= @calls_a_row or (ended && calls > 0) do
        row(task, tried, machine, one, before)
        Shapes.to_data(one)
      else
        Map.put_new(before, "model", one.model)
      end
    end
  end

  defp row(task, tried, machine, one, before) do
    since = Map.new(@kinds, &{&1, max(one[&1] - (before[to_string(&1)] || 0), 0)})
    step_run = Job.step_run(task)

    {:ok, _row} =
      %{
        site_id: task.site_id,
        key: Enum.join(["coding", task.id, tried.attempt, one.model, one.calls], ":"),
        kind: :agent,
        run_id: task.run_id,
        step_run_id: step_run && step_run.id,
        workflow_id: step_run && step_run.calculations.workflow_id,
        trigger_id: step_run && step_run.calculations.trigger_id,
        project_id: task.project_id,
        groups: task.groups,
        person_id: machine.owner_id
      }
      |> Map.merge(since |> Map.put(:model, one.model) |> usage(tried.model))
      |> Spend.record()
  end

  ## How it ended

  defp ended(%{state: state} = task, tried, %{ended: ended} = report)
       when ended in ["failed", "limit"] and state in @working do
    why = (report.why || gettext("Its agent ended.")) |> Clean.text() |> String.slice(0, 300)

    written =
      if ended == "failed" and not began?(task, tried, report),
        do: Tasks.give_back(task, why),
        else: Tasks.fail(task, why)

    case written do
      {:ok, task} -> task
      {:error, _moved} -> task
    end
  end

  defp ended(%{state: state} = task, _tried, %{ended: nil}) when state in @working do
    tried = Tried.of(task)

    with true <- tried.dollars + tried.counted >= Ready.limit(task),
         {:ok, task} <- Tasks.fail(task, gettext("It reached the most it may cost.")) do
      task
    else
      _below_or_moved -> task
    end
  end

  defp ended(task, _tried, _report), do: task

  defp began?(task, tried, report),
    do: Enum.any?([report.turn > 0, report.tokens != [], task.session, tried.turns > 0])
end
