# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Eval.Work do
  @moduledoc """
  The coding task of one try of a case (`MishkaAutomation.Coding.Eval.Subject`): made once for a run, a case and
  a try (`step_key`), kept for the machine the run tries, and never pushed. A person sees it on its own page,
  with its log and its diff.

  ## What came of it

  | The task | The try |
  |---|---|
  | its checks passed, or said no after the last fix round | its outcome, for the checks of the case |
  | its agent ended without handing anything in, gave it back, or reached its limit in dollars or minutes | its outcome too: the task is not solved |
  | its checks had no result, its machine could not start it or was away, a person stopped it | no result, since that says nothing of the agent |

  The runner tells what the last turn cost a moment after the end, so a task that is over waits for that.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.Coding.{Checks, Tasks}
  alias MishkaAutomation.Coding.Checks.Outcome
  alias MishkaAutomation.Coding.Dispatch.Tried
  alias MishkaAutomation.CodingTask
  alias MishkaAutomationWeb.Routes

  @again 20
  @away_minutes 60
  @told_seconds 120
  @working [:claimed, :planning, :writing, :waiting]

  @doc "What the try `asked` of `example` gave, a `kase` tried on the machine of `state`; it starts the work when nobody did."
  @spec outcome(struct(), MishkaAutomation.Coding.Eval.Case.t(), map()) ::
          {:ok, map()}
          | {:no_result, String.t()}
          | {:no_result, String.t(), map()}
          | {:later, pos_integer()}
  def outcome(%{asked: asked} = example, kase, state) do
    keys = for try <- 1..asked.tries, do: key(asked.run_id, example.id, try)
    tasks = state.site_id |> read(keys) |> Map.new(&{&1.step_key, &1})

    case tasks[key(asked.run_id, example.id, asked.try)] do
      nil -> start(key(asked.run_id, example.id, asked.try), kase, state)
      task -> task |> in_time(kase, state) |> came(tasks, kase, state)
    end
  end

  defp key(run_id, case_id, try), do: Enum.join(["eval", run_id, case_id, try], ":")

  defp read(site_id, keys) do
    CodingTask
    |> Ash.Query.filter(step_key in ^keys)
    |> Ash.read!(tenant: site_id, authorize?: false)
  end

  defp start(key, kase, %{machine: machine} = state) do
    given =
      kase
      |> Map.take([
        :project_id,
        :connection_id,
        :repository,
        :base,
        :title,
        :body,
        :checks,
        :check_options,
        :rounds
      ])
      |> Map.merge(%{
        source: gettext("a case on Evals"),
        budget: Decimal.new(kase.dollars),
        agent: machine.agent,
        runs_on: machine.kind,
        machine_id: machine.id,
        only_machine_id: machine.id,
        made_by_id: state.reader_id,
        step_key: key
      })

    CodingTask
    |> Changeset.for_create(:for_eval, given, tenant: state.site_id, authorize?: false)
    |> Ash.create()
    |> case do
      {:ok, _task} -> {:later, @again}
      {:error, %{errors: [%{message: why} | _more]}} when is_binary(why) -> {:no_result, why}
      {:error, _refused} -> {:no_result, said(gettext_noop("Its task could not be made."))}
    end
  end

  ## How long

  # Nobody waits for ever: neither for a machine that is away nor for its agent. What was given back goes to no
  # other machine, and the same one would only try again.
  defp in_time(%{ended_at: nil, given_back_by: [_one | _more]} = task, _kase, _state),
    do: drop(task, given_back(task.given_back_why))

  defp in_time(%{state: :ready} = task, _kase, %{machine: %{seen_at: seen_at}}) do
    if past?(task.inserted_at, @away_minutes) and
         (is_nil(seen_at) or past?(seen_at, @away_minutes)),
       do:
         drop(
           task,
           said(gettext_noop("Its machine was not there for {$minutes} minutes."),
             minutes: @away_minutes
           )
         ),
       else: task
  end

  defp in_time(%{ended_at: nil} = task, %{minutes: minutes}, _state) do
    if past?(task.claimed_at, minutes),
      do:
        drop(
          task,
          said(gettext_noop("It took longer than its {$minutes} minutes."), minutes: minutes)
        ),
      else: task
  end

  defp in_time(over, _kase, _state), do: over

  defp given_back(nil), do: said(gettext_noop("It was given back."))
  defp given_back(why), do: said(gettext_noop("It was given back: {$why}"), why: why)

  defp past?(at, minutes), do: DateTime.diff(DateTime.utc_now(), at, :minute) >= minutes

  # One that moved at this moment is looked at again next time.
  defp drop(task, why) do
    case Tasks.act(task, :drop, %{why: String.slice(why, 0, 300)}) do
      {:ok, task} -> task
      {:error, _moved} -> task
    end
  end

  ## What came

  # The tries of a case are read once, together, when the last of them is over.
  defp came(task, tasks, kase, state) do
    if Enum.all?([task | tasks |> Map.delete(task.step_key) |> Map.values()], &over?/1),
      do: answer(task, kase, state),
      else: {:later, @again}
  end

  defp over?(%{ended_at: nil}), do: false

  defp over?(task) do
    tried = Tried.of(task)

    not Tried.this?(tried, task) or tried.over or
      DateTime.diff(DateTime.utc_now(), task.ended_at, :second) > @told_seconds
  end

  defp answer(%{state: :stopped} = task, kase, state) do
    if its_own?(task),
      do: given("cut_off", task, nil, kase, state),
      else:
        {:no_result, task.stopped_why || said(gettext_noop("Its task was stopped.")), spent(task)}
  end

  defp answer(%{state: :done} = task, kase, state),
    do: given("passed", task, Checks.last(task), kase, state)

  defp answer(%{state: :failed} = task, kase, state) do
    submit = Checks.last(task)

    case unsaid(task, submit) do
      nil -> given("failed", task, submit, kase, state)
      why -> {:no_result, why, spent(task)}
    end
  end

  # Whether the agent itself came to no end: too late, or it gave up after it began. A machine that could not
  # even start it, and a person who stopped it, say nothing of the agent.
  defp its_own?(%{stopped_by_id: id}) when is_binary(id), do: false
  defp its_own?(%{given_back_by: [_one | _more]} = task), do: task.turn > 0
  defp its_own?(%{stopped_from: from}), do: from in @working

  # What the site could not check says nothing of the agent.
  defp unsaid(task, %{state: :no_result} = submit),
    do:
      said(gettext_noop("The checks have no result: {$why}"),
        why: submit.why || task.stopped_why || ""
      )

  defp unsaid(task, nil) do
    with {:error, why} <- Checks.unready(task), do: why
  end

  defp unsaid(_task, _submit), do: nil

  defp given(ended, task, submit, kase, state) do
    {:ok,
     task
     |> spent()
     |> Map.merge(%{
       data: %{
         ended: ended,
         why: task.stopped_why,
         task_id: task.id,
         machine: to_string(state.machine.name),
         agent: state.agent,
         model: state.model,
         rounds: kase.rounds,
         rounds_used: task.fix_round,
         checks: results(submit),
         files: if(submit, do: Enum.map(submit.files, &Map.take(&1, ~w(path added removed)))),
         commits: submit && length(submit.subjects)
       },
       ms: DateTime.diff(task.ended_at, task.claimed_at || task.inserted_at, :millisecond)
     })}
  end

  # What an agent that was cut off spent last nobody told, so the try counts as the most it may cost.
  defp spent(task),
    do: %{cost: task.cost, open: task.state == :stopped and task.stopped_from in @working}

  defp results(nil), do: []

  defp results(submit) do
    heads =
      for %{"at" => "head"} = one <- submit.results, into: %{}, do: {one["key"], one["state"]}

    for key <- submit.wanted,
        do: %{key: key, label: Outcome.label(key), state: Map.get(heads, key, "no_result")}
  end

  ## The end of a run

  @doc "Stops the tasks of `run` that still go on: its agents hear it at their next call."
  @spec dropped(struct()) :: :ok
  def dropped(%{id: id, site_id: site_id}) do
    CodingTask
    |> Ash.Query.filter(
      kind == :eval and contains(step_key, ^"eval:#{id}:") and state not in ^CodingTask.ended()
    )
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.each(&drop(&1, said(gettext_noop("The run of its suite is over."))))
  end

  @doc "The page of the task `id`, for one that is kept no more too."
  @spec path(String.t()) :: String.t()
  def path(id), do: Routes.coding_job_path(id)

  # Kept as data, so with no marks around its values.
  defp said(sentence, bindings \\ []), do: plain("default", sentence, bindings)
end
