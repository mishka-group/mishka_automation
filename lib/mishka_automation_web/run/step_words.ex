# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Run.StepWords do
  @moduledoc """
  Where a step of a run stands, and the words for it: the one place the lane, "What each step did",
  a step's log and the builder's Logs chip ask, so they never say two things of one step.

  `at/2` reads it from the step's newest step run and the facts of its run:

    * `:over?`: the run ended without it, so a step still said to run or wait is stopped;
    * `:asks?`: a person's answer is what it waits for;
    * `:held?`: it waits for room in a budget;
    * `:needs?`: what it cannot run without is missing, such as a tool that is off (#348);
    * `:called?`: it waits for the run of the workflow it runs to end;
    * `:outside?`: it waits for an answer from outside (`MishkaAutomation.Engine.Outside`);
    * `:try`: a failed try is followed by another one, `{the next try, how many it may have}`.

  `state/1` is its state in the lane (`MishkaCmsCoreWeb.Live.Admin.Stepper`), `short/1` the line
  under it there and `long/1` its sentence.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  @typedoc """
  Where a step stands: its step run's own state, what it waits for, or `:again` for a person's step that
  sent the run back for changes and asks once the run comes to it again.
  """
  @type at ::
          :running
          | :succeeded
          | :kept
          | :failed
          | :skipped
          | :cancelled
          | :branches
          | :person
          | :budget
          | :needs
          | :called
          | :outside
          | :time
          | :again
          | {:try, pos_integer(), pos_integer()}

  @type facts :: %{
          optional(:needs?) => boolean(),
          optional(:called?) => boolean(),
          optional(:outside?) => boolean(),
          :over? => boolean(),
          :asks? => boolean(),
          :held? => boolean(),
          :try => {pos_integer(), pos_integer()} | nil
        }

  @doc """
  Where the step whose newest step run is `step_run` stands.

      iex> alias MishkaAutomationWeb.Run.StepWords
      iex> facts = %{over?: false, asks?: false, held?: false, try: nil}
      iex> StepWords.at(%{state: :waiting}, facts)
      :time
      iex> StepWords.at(%{state: :waiting}, %{facts | over?: true})
      :cancelled
      iex> StepWords.at(%{state: :failed}, %{facts | try: {2, 5}})
      {:try, 2, 5}
  """
  @spec at(map(), facts()) :: at()
  def at(%{state: open}, %{over?: true}) when open in [:running, :waiting], do: :cancelled
  def at(%{state: :failed}, %{over?: false, try: {next, most}}), do: {:try, next, most}
  def at(%{state: :failed}, %{over?: false, asks?: true}), do: :person
  def at(%{state: :waiting, branches_total: total}, _facts) when total > 0, do: :branches
  def at(%{state: :waiting}, %{asks?: true}), do: :person
  def at(%{state: :waiting}, %{needs?: true}), do: :needs
  def at(%{state: :waiting}, %{held?: true}), do: :budget
  def at(%{state: :waiting}, %{called?: true}), do: :called
  def at(%{state: :waiting}, %{outside?: true}), do: :outside
  def at(%{state: :waiting}, _facts), do: :time
  def at(%{state: state}, _facts), do: state

  @doc "The state of the lane a step that stands `at` is drawn in."
  @spec state(at()) :: atom()
  def state(:running), do: :run
  def state(:succeeded), do: :done
  def state(:kept), do: :kept
  def state(:failed), do: :fail
  def state(:skipped), do: :skipped
  def state(:cancelled), do: :stopped
  def state(_waits), do: :wait

  @doc "The line under a step that stands `at`; nil when its state says it all, or its time does."
  @spec short(at()) :: String.t() | nil
  def short(:running), do: gettext("working")
  def short(:person), do: gettext("a person")
  def short(:budget), do: gettext("a budget")
  def short(:needs), do: gettext("something is off")
  def short(:called), do: gettext("the other workflow")
  def short(:outside), do: gettext("an outside answer")
  def short(:time), do: gettext("its time")
  def short(:again), do: gettext("asks again")

  def short({:try, next, most}),
    do: gettext("waiting for try {$n} of {$total}", n: next, total: most)

  def short(:kept), do: gettext("not run again")
  def short(:failed), do: gettext("stopped")
  def short(:skipped), do: gettext("the run went another way")
  def short(_at), do: nil

  @doc "The sentence for a step that stands `at`; nil for one that ended, whose result says it."
  @spec long(at()) :: String.t() | nil
  def long(:running), do: gettext("Working…")
  def long(:person), do: gettext("Waits for a person")
  def long(:budget), do: gettext("Waits for room in a budget")
  def long(:needs), do: gettext("Waits: its tool, or something else it needs, is off")
  def long(:called), do: gettext("Waits for the workflow it runs to end")
  def long(:outside), do: gettext("Waits for an answer from outside")
  def long(:time), do: gettext("Waits for its time")
  def long(:again), do: gettext("Waits for a person again, once the changes are made")

  def long({:try, next, most}),
    do: gettext("Waiting for try {$n} of {$total}", n: next, total: most)

  def long(:cancelled), do: gettext("Stopped")
  def long(_at), do: nil
end
