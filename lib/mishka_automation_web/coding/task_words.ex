# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.TaskWords do
  @moduledoc """
  What the pages say of a coding task (`MishkaAutomation.CodingTask`, #40, #70): its state as a pill,
  its column on the factory floor, who has it, its stages and the lines of its log. It reads
  what the page loaded, no row. A task that was done when its run was stopped (`run_stopped?`) is said to be
  stopped.

  A task with a repository has the six stages of `MishkaAutomation.Coding.Tasks.Stage`. One without has
  two, the work and handing it in, since nothing of it is checked, reviewed or merged.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Coding.Tasks.Stage
  alias MishkaAutomation.CodingTask
  alias MishkaAutomationWeb.Coding.MachineWords
  alias MishkaAutomationWeb.Design

  # How many letters of a title the trail of a page shows.
  @crumb 32
  @moving [:planning, :writing, :checking, :opening]

  @columns [:ready, :claimed, :working, :checks, :person, :ended]

  @typedoc "How far a stage is, as `MishkaAutomationWeb.Components.step_bar/1` draws one."
  @type step :: :done | :run | :wait | :fail | :todo

  @doc "The pill of its state."
  @spec state(CodingTask.t()) :: map()
  def state(%{run_stopped?: true}), do: entry(:stopped)

  def state(%{repository: nil, state: :planning}),
    do: entry(:info, gettext("Planning"), "mk-pulse-i")

  def state(%{repository: nil, state: :writing}),
    do: entry(:info, gettext("Working on it"), "mk-pulse-i")

  def state(%{state: state}), do: entry(state)

  defp entry(:ready), do: entry(:mute, gettext("Ready"))
  defp entry(:claimed), do: entry(:info, gettext("Claimed"))

  defp entry(:planning),
    do: entry(:info, gettext("Planning: it reproduces the bug"), "mk-pulse-i")

  defp entry(:writing), do: entry(:info, gettext("Writing the fix"), "mk-pulse-i")
  defp entry(:checking), do: entry(:warn, gettext("Checking on the server"), "mk-pulse-a")
  defp entry(:waiting), do: entry(:warn, gettext("Waits for a person"), "mk-pulse-a")
  defp entry(:opening), do: entry(:info, gettext("Opening the pull request"), "mk-pulse-i")
  defp entry(:done), do: entry(:ok, gettext("Done"))
  defp entry(:failed), do: entry(:bad, gettext("Failed: a person takes over"))
  defp entry(:stopped), do: entry(:mute, gettext("Stopped"))

  defp entry(tone, label, pulse \\ nil),
    do: tone |> Design.tone() |> Map.merge(%{label: label, pulse: pulse})

  @doc "The columns of the floor, in order."
  @spec columns() :: [atom()]
  def columns, do: @columns

  @doc "The column a task stands in."
  @spec column(CodingTask.t()) :: atom()
  def column(%{state: :ready}), do: :ready
  def column(%{state: :claimed}), do: :claimed
  def column(%{state: :checking}), do: :checks
  def column(%{state: state}) when state in [:waiting, :failed], do: :person
  def column(%{state: state}) when state in [:done, :stopped], do: :ended
  def column(_working), do: :working

  @doc "The name of a column."
  @spec column_name(atom()) :: String.t()
  def column_name(:ready), do: gettext("Ready")
  def column_name(:claimed), do: gettext("Claimed")
  def column_name(:working), do: gettext("Working")
  def column_name(:checks), do: gettext("Server checks")
  def column_name(:person), do: gettext("Waits for a person")
  def column_name(:ended), do: gettext("Done today")

  @doc "Whether something happens on it now."
  @spec moving?(CodingTask.t()) :: boolean()
  def moving?(%{state: state}), do: state in @moving

  @doc "The repository without its owner, as a narrow place shows it, or that the task has none."
  @spec short(String.t() | nil) :: String.t()
  def short(nil), do: gettext("No repository")
  def short(repository), do: repository |> String.split("/") |> List.last()

  @doc "The repository, and the number of what it is about."
  @spec about(CodingTask.t()) :: String.t()
  def about(%{repository: repository, number: nil}), do: short(repository)
  def about(%{repository: repository, number: number}), do: "#{short(repository)} · #{number}"

  @doc """
  What it is called at the end of its page's trail: its repository, and the start of its title when it has none.

      iex> alias MishkaAutomationWeb.Coding.TaskWords
      iex> TaskWords.crumb(%{repository: "acme/shop", title: "Fix the cart"})
      "shop"
      iex> TaskWords.crumb(%{repository: nil, title: "Sum up what the customers of May asked for"})
      "Sum up what the customers of…"
      iex> TaskWords.crumb(%{repository: nil, title: "Count the words"})
      "Count the words"
  """
  @spec crumb(map()) :: String.t()
  def crumb(%{repository: nil, title: title}) do
    case String.length(title) > @crumb do
      true -> (title |> String.slice(0, @crumb) |> String.replace(~r/\s+\S*$/u, "")) <> "…"
      false -> title
    end
  end

  def crumb(%{repository: repository}), do: short(repository)

  @doc "Its line under the title: the repository, where it came from and its branch."
  @spec meta(CodingTask.t()) :: String.t()
  def meta(task) do
    [task.repository, task.source, task.branch && gettext("branch {$name}", name: task.branch)]
    |> joined(task)
  end

  @doc "Where the work comes from, then its repository, as a line of its own."
  @spec from(CodingTask.t()) :: String.t()
  def from(task), do: joined([task.source, task.repository], task)

  defp joined(parts, task) do
    parts
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" · ")
    |> begun(task, Enum.find(parts, & &1))
  end

  # The line starts as a sentence does, unless it starts with a name: a repository, an address, or the
  # workflow a step belongs to.
  defp begun(line, %{kind: kind, source: "" <> source}, source) when kind != :step do
    if String.contains?(source, "/"),
      do: line,
      else:
        line |> String.slice(0, 1) |> String.upcase() |> Kernel.<>(String.slice(line, 1..-1//1))
  end

  defp begun(line, _task, _first), do: line

  @doc "Who has it, or whom it waits for. `mine?` is whether the reader may answer what it asks."
  @spec who(CodingTask.t(), boolean()) :: String.t()
  def who(task, mine? \\ false)

  def who(%{state: :ready, machine: %{name: name}}, _mine?),
    do: gettext("For {$name}", name: name)

  def who(%{state: :ready, agent: nil}, _mine?), do: gettext("Nobody yet")

  def who(%{state: :ready} = task, _mine?),
    do: gettext("For any {$agent}", agent: MachineWords.agent(task))

  def who(%{state: :waiting}, true), do: gettext("Asks you")
  def who(%{state: :waiting}, false), do: gettext("Asks a person")
  def who(%{state: :failed}, _mine?), do: gettext("Needs a person")
  def who(%{state: :stopped}, _mine?), do: gettext("Stopped")
  def who(%{run_stopped?: true}, _mine?), do: gettext("Stopped")
  def who(%{state: :done, pull_request: nil}, _mine?), do: gettext("Done")
  def who(%{state: :done}, _mine?), do: gettext("Pull request open")

  def who(%{state: :checking, fix_round: round, rounds: rounds} = task, _mine?) when round > 0 do
    gettext("{$stage} · fix round {$round} of {$rounds}",
      stage: stage_name(task.stage),
      round: round,
      rounds: rounds
    )
  end

  def who(%{state: :checking, stage: stage}, _mine?), do: stage_name(stage)
  def who(task, _mine?), do: worker(task)

  @doc "Its agent and the machine it runs on."
  @spec worker(CodingTask.t()) :: String.t()
  def worker(%{machine: %{name: name} = machine}), do: "#{MachineWords.agent(machine)} · #{name}"
  def worker(%{agent: nil}), do: gettext("Nobody yet")
  def worker(task), do: MachineWords.agent(task)

  @doc "The icon and tone of who has it."
  @spec mark(CodingTask.t()) :: {String.t(), atom()}
  def mark(%{state: :waiting}), do: {"user", :warn}
  def mark(%{state: :failed}), do: {"user", :bad}
  def mark(%{state: :checking}), do: {"server", :ok}
  def mark(%{state: state}) when state in [:ready, :stopped], do: {"dots", :mute}
  def mark(%{run_stopped?: true}), do: {"dots", :mute}
  def mark(%{state: :done}), do: {"check", :ok}
  def mark(_working), do: {"code", :info}

  @doc "Its stages, each with its name, its line and how far it is."
  @spec stages(CodingTask.t()) :: [%{name: String.t(), sub: String.t(), step: step()}]
  def stages(task) do
    for {stage, step} <- Enum.zip(has(task), steps(task)),
        do: %{name: stage_name(stage), sub: stage_line(stage, task), step: step}
  end

  defp has(%{repository: nil}), do: [:work, :hand_in]
  defp has(_task), do: Stage.all()

  @doc """
  How far each of its stages is.

      iex> alias MishkaAutomationWeb.Coding.TaskWords
      iex> TaskWords.steps(%{state: :writing, stage: :fix})
      [:done, :run, :todo, :todo, :todo, :todo]
      iex> TaskWords.steps(%{state: :waiting, stage: :pull_request}) |> List.last()
      :wait
      iex> TaskWords.steps(%{state: :done, stage: :pull_request}) |> Enum.uniq()
      [:done]
      iex> TaskWords.steps(%{repository: nil, state: :writing, stage: :fix})
      [:run, :todo]

  A task ends with its checks when no pull request was opened for it:

      iex> MishkaAutomationWeb.Coding.TaskWords.steps(%{state: :done, stage: :review})
      [:done, :done, :done, :done, :todo, :todo]
  """
  @spec steps(map()) :: [step()]
  def steps(%{repository: nil, state: :done}), do: [:done, :done]

  def steps(%{state: :done, stage: :review}),
    do: Enum.map(Stage.all(), &if(&1 in [:review, :pull_request], do: :todo, else: :done))

  def steps(%{state: :done}), do: Enum.map(Stage.all(), fn _stage -> :done end)

  def steps(%{state: state, stage: stage} = task) do
    stages = has(task)
    at = Enum.find_index(stages, &(&1 == stage)) || 0

    for {_stage, index} <- Enum.with_index(stages) do
      cond do
        index < at -> :done
        index == at -> step(state)
        true -> :todo
      end
    end
  end

  defp step(:waiting), do: :wait
  defp step(:failed), do: :fail
  defp step(state) when state in [:ready, :stopped], do: :todo
  defp step(_working), do: :run

  @doc "The name of a stage."
  @spec stage_name(atom()) :: String.t()
  def stage_name(:reproduce), do: gettext("Reproduce")
  def stage_name(:fix), do: gettext("Smallest fix")
  def stage_name(:checks), do: gettext("Server checks")
  def stage_name(:evidence), do: gettext("Evidence")
  def stage_name(:review), do: gettext("Review")
  def stage_name(:pull_request), do: gettext("Pull request")
  def stage_name(:work), do: gettext("The work")
  def stage_name(:hand_in), do: gettext("Handed in")

  defp stage_line(:work, _task), do: gettext("as the task says")
  defp stage_line(:hand_in, %{output_shape: nil}), do: gettext("its answer, and its files")
  defp stage_line(:hand_in, _task), do: gettext("the answer fits what was asked")
  defp stage_line(stage, _task), do: stage_line(stage)

  defp stage_line(:reproduce), do: gettext("a failing test first")
  defp stage_line(:fix), do: gettext("on its own branch")
  defp stage_line(:checks), do: gettext("every one must pass")
  defp stage_line(:evidence), do: gettext("before and after")
  defp stage_line(:review), do: gettext("another model")
  defp stage_line(:pull_request), do: gettext("a person says yes")

  @doc "What decides that it is done, a sentence under its title."
  @spec passes(CodingTask.t()) :: String.t()
  def passes(%{repository: nil}),
    do: gettext("It is done when its agent hands in what was asked for.")

  def passes(_task), do: gettext("Only checks on the server can pass it.")

  @doc "The short words before a line of the log: the turn, or who says it."
  @spec line_mark(MishkaAutomation.CodingLine.t()) :: String.t()
  def line_mark(%{tag: :turn, turn: turn}) when is_integer(turn) and turn > 0,
    do: gettext("turn {$number}", number: turn)

  def line_mark(%{tag: :turn}), do: gettext("agent")
  def line_mark(%{tag: :git}), do: gettext("git")
  def line_mark(%{tag: :server}), do: gettext("server")
  def line_mark(%{tag: :proof}), do: gettext("proof")
  def line_mark(%{tag: :review}), do: gettext("review")
  def line_mark(%{tag: :ready}), do: gettext("ready")
  def line_mark(%{tag: :stopped}), do: gettext("stopped")
  def line_mark(%{tag: :done}), do: gettext("done")

  @doc "The colour of a line of the log on its dark ground."
  @spec line_class(MishkaAutomation.CodingLine.t()) :: String.t()
  def line_class(%{tag: tag}) when tag in [:proof, :review, :done], do: "text-[#4fd39f]"
  def line_class(%{tag: :stopped}), do: "text-[#f08aa0]"
  def line_class(%{tag: tag}) when tag in [:ready, :server], do: "text-[#f0b453]"
  def line_class(_turn), do: "text-[#c9c7d1]"
end
