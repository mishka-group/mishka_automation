# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Restart do
  @moduledoc """
  What a job of a run, a branch or an eval suite does when its server is told to stop, as at every deploy
  (ADR 0085).

  Oban lets the jobs at work go on for its grace (`shutdown_grace_period`, 15 seconds unless the host
  says another) and then ends them, when nobody is left who could write that down. Such a job stays
  `executing` until Oban's Lifeline gives it back, 30 minutes later in the CMS. So these jobs end before that:

    * no job and no step begins on a server that stops (`run/3`, `stopping?/1`): it is left to the next server;
    * a job still at work 8 seconds after the stop began ends its work and puts itself back (`run/3`), for the
      next server to take at once. That uses up none of its tries;
    * a job of the call lane (`MishkaAutomation.Engine.Lane`) gets the whole grace, less two seconds: what its
      model answers is paid for.

  A step that was cut is as after a crash (`docs/when-a-step-runs-twice.md`): a keyed one is called
  again with its key, one that must not repeat is not called again.

      config :mishka_automation, MishkaAutomation.Engine.Restart, cut_after: 20_000

  is for a host that gives its server longer. The cut never comes later than two seconds before the grace
  ends, so the grace has to be longer too, and the time the host waits before it kills the server.

  A job looks once a second whether its queue stops (`Oban.check_queue/2`): a message to the queue's own process,
  no query.
  """

  alias AshOban.Errors.SnoozeJob
  alias MishkaAutomation.Engine.Lane

  @cut_after 8_000
  @margin 2_000
  @look 1_000

  @doc """
  Does `work` for the job whose action has `context`: `{:ok, answer}`, or `{:error, snooze}` when its server
  stops, to be added to the changeset, which puts the job back.

  `said` is called with a key of its own for each time a server stopped in the middle of the job's work: as the job is
  cut, or as it begins again after its server was lost. The work is a process linked to the
  job, so it ends with it. An action no queue runs does its work itself.
  """
  @spec run(map(), (String.t() -> any()), (-> answer)) :: {:ok, answer} | {:error, Exception.t()}
        when answer: term()
  def run(%{ash_oban: %{job: %{conf: %{}} = job}}, said, work) do
    case queue(job) do
      %{shutdown_started_at: nil} ->
        if lost?(job), do: said.("server_lost:#{job.id}:#{job.attempt}")
        work |> begin() |> watch(job, said)

      %{shutdown_started_at: _stops} ->
        put_back()

      nil ->
        {:ok, work.()}
    end
  end

  def run(_context, _said, work), do: {:ok, work.()}

  @doc "Whether the queue that does the work of `state` (its `:queue`) was told to stop."
  @spec stopping?(map()) :: boolean()
  def stopping?(%{queue: queue}) when not is_nil(queue),
    do: match?(%{shutdown_started_at: %DateTime{}}, Oban.check_queue(queue: queue))

  def stopping?(_no_job), do: false

  @doc """
  How long after the stop began a job is cut, in milliseconds: `cut_after`, and never later than two seconds
  before the `grace` ends, which is when a job of the call lane is cut (`:infinity`).
  """
  @spec cut_ms(non_neg_integer(), timeout()) :: non_neg_integer()
  def cut_ms(grace, cut_after), do: cut_after |> min(grace - @margin) |> max(0)

  @doc """
  How much is left of `ms` milliseconds since the queue `queue` of the Oban `conf` was told to stop, as
  `cut_ms/2` bounds them; 0 when it was not.
  """
  @spec left_ms(Oban.Config.t(), String.t(), non_neg_integer()) :: non_neg_integer()
  def left_ms(conf, queue, ms) do
    case conf |> queue(queue) |> left(conf, ms) do
      :goes_on -> 0
      left -> left
    end
  end

  defp queue(%{conf: conf, queue: queue}), do: queue(conf, queue)
  defp queue(conf, queue), do: Oban.check_queue(conf.name, queue: queue)

  # What the work raises is raised in the job, whose worker knows what to do with it.
  defp begin(work) do
    Task.async(fn ->
      try do
        {:ok, work.()}
      rescue
        error -> {:raised, error, __STACKTRACE__}
      end
    end)
  end

  defp watch(work, job, said) do
    case Task.yield(work, @look) do
      nil ->
        work
        |> looked(left(queue(job), job.conf, job.queue |> Lane.of_queue() |> cut_after()))
        |> ended(work, job, said)

      ended ->
        ended(ended, work, job, said)
    end
  end

  # The work's answer still counts when it comes as the job is cut.
  defp looked(_work, :goes_on), do: :goes_on
  defp looked(work, left), do: Task.yield(work, left) || Task.shutdown(work, :brutal_kill)

  defp ended(:goes_on, work, job, said), do: watch(work, job, said)
  defp ended({:ok, {:ok, answer}}, _work, _job, _said), do: {:ok, answer}
  defp ended({:ok, {:raised, error, stack}}, _work, _job, _said), do: reraise(error, stack)

  defp ended(_cut, _work, job, said) do
    said.("server_stopped:#{job.id}:#{job.attempt}:#{job.meta["snoozed"] || 0}")
    put_back()
  end

  defp left(%{shutdown_started_at: %DateTime{} = began}, conf, ms) do
    cut = cut_ms(conf.shutdown_grace_period, ms)
    max(cut - DateTime.diff(DateTime.utc_now(), began, :millisecond), 0)
  end

  defp left(_runs, _conf, _ms), do: :goes_on

  @doc "How long a job of `lane` may go on once the stop began, before `cut_ms/2` holds it to the grace."
  @spec cut_after(Lane.t()) :: timeout()
  def cut_after(:call), do: :infinity

  def cut_after(:work),
    do:
      :mishka_automation
      |> Application.get_env(__MODULE__, [])
      |> Keyword.get(:cut_after, @cut_after)

  defp put_back, do: {:error, SnoozeJob.exception(snooze_for: 0)}

  # Oban writes down how each attempt ended; one that is missing was lost with its server.
  defp lost?(%{attempt: attempt, errors: errors}),
    do: attempt > 1 and not Enum.any?(errors, &(&1["attempt"] == attempt - 1))
end
