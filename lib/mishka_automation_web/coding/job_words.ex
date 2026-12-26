# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.JobWords do
  @moduledoc """
  The words of the page of one coding task (#70): its facts, where its work comes from, who said what in
  its conversation and what became of a request of its agent.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Coding.Dispatch.Tried
  alias MishkaAutomation.{CodingLine, CodingMessage, CodingTask}
  alias MishkaAutomationWeb.Coding.{MachineWords, TaskWords}
  alias MishkaAutomationWeb.Design
  alias MishkaAutomationWeb.Templates.RunRows

  @doc "The agent of `task`, or that anyone may take it."
  @spec agent(CodingTask.t()) :: String.t()
  def agent(%{machine: %{agent: _key} = machine}), do: MachineWords.agent(machine)
  def agent(%{agent: nil}), do: gettext("Whoever takes it")
  def agent(task), do: MachineWords.agent(task)

  @doc "When its machine took it."
  @spec started(CodingTask.t()) :: String.t()
  def started(%{claimed_at: nil}), do: gettext("not yet")
  def started(%{claimed_at: at}), do: RunRows.ago(at)

  @doc "Who gave its work from outside to a machine without a strict sandbox, and when."
  @spec vouched(CodingTask.t()) :: String.t()
  def vouched(%{vouched_machine: %{name: machine}} = task),
    do:
      gettext("{$who} gave it to {$machine} {$when}",
        who: task.vouched_by_text || gettext("A person"),
        machine: machine,
        when: RunRows.ago(task.vouched_at)
      )

  def vouched(task),
    do:
      gettext("{$who} gave it to a machine that is gone {$when}",
        who: task.vouched_by_text || gettext("A person"),
        when: RunRows.ago(task.vouched_at)
      )

  @doc "Its turns. An agent on somebody's machine tells none, which is not the same as none taken."
  @spec turns(CodingTask.t()) :: String.t()
  def turns(%{turn: 0}), do: gettext("its agent does not say")
  def turns(%{turn: turn}), do: to_string(turn)

  @doc "The addresses its agent asked for in the last attempt that are not on the site's list, or nil."
  @spec refused(CodingTask.t()) :: String.t() | nil
  def refused(task) do
    case for %{"what" => "host", "name" => name} <- Tried.of(task).refused, do: name do
      [] -> nil
      names -> Enum.join(names, ", ")
    end
  end

  @doc "What it cost, as `turns/1` says what nobody told."
  @spec cost(CodingTask.t()) :: String.t()
  def cost(%{cost: cost}) do
    case Decimal.gt?(cost, 0) do
      true ->
        gettext("${$cost}, as its machine says",
          cost: cost |> Decimal.round(2) |> Decimal.to_string(:normal)
        )

      false ->
        gettext("its agent does not say")
    end
  end

  @doc "Where the work comes from, under \"The work\"."
  @spec from(CodingTask.t()) :: String.t()
  def from(task) do
    [task.source, task.repository]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" · ")
  end

  @doc "What the question before \"Take it over\" says."
  @spec taken_over(CodingTask.t()) :: String.t()
  def taken_over(%{kind: :step}) do
    gettext(
      "The agent is done with it, and the task is yours. Its workflow does not wait for you: the step ends as stopped. This cannot be taken back."
    )
  end

  def taken_over(%{branch: nil}),
    do: gettext("The agent is done with it, and the task is yours.")

  def taken_over(%{branch: branch}) do
    gettext(
      "The agent is done with it. The branch {$name} stays, with everything it tried, and the task is yours.",
      name: branch
    )
  end

  ## The conversation

  @doc "Who said an entry of the conversation, as `user` reads it, and how it is drawn."
  @spec speaker(CodingLine.t() | CodingMessage.t(), CodingTask.t(), map()) :: map()
  def speaker(%CodingMessage{person_id: id}, _task, %{id: id}),
    do: speaker(gettext("You"), :person, "user", "bg-[#5b57d6] text-white")

  def speaker(%CodingMessage{person_text: name}, _task, _user),
    do: speaker(name || gettext("A person"), :person, "user", "bg-[#eeedfb] text-[#4f4bcc]")

  def speaker(%CodingLine{tag: :turn}, task, _user),
    do: speaker(agent(task), :agent, "bot", "bg-[#eeedfb] text-[#4f4bcc]")

  def speaker(%CodingLine{tag: :git}, _task, _user),
    do: speaker(gettext("The branch"), :site, "git", "bg-[#f2f1ec] text-[#5c5a54]")

  def speaker(_line, _task, _user),
    do: speaker(gettext("The server"), :site, "server", "bg-[#e9f6ef] text-[#177a53]")

  defp speaker(who, side, icon, mark), do: %{who: who, side: side, icon: icon, mark: mark}

  @doc "When it was said, and whether the agent read what a person wrote."
  @spec said_at(CodingLine.t() | CodingMessage.t()) :: String.t()
  def said_at(%CodingMessage{read_at: nil, inserted_at: at}),
    do: gettext("{$when}, not read yet", when: RunRows.ago(at))

  def said_at(%{inserted_at: at}), do: RunRows.ago(at)

  @doc "Whether an agent holds the task and so reads what a person writes."
  @spec hears?(CodingTask.t()) :: boolean()
  def hears?(%{state: state}), do: state in CodingTask.held()

  ## The requests

  @doc "What became of a request, as a pill."
  @spec answer(CodingMessage.t()) :: map()
  def answer(%{answer: nil}), do: pill(:warn, gettext("Waits for a person"))
  def answer(%{answer: :approved}), do: pill(:ok, gettext("Approved once"))
  def answer(%{answer: :answered}), do: pill(:ok, gettext("Answered in words"))
  def answer(%{answer: :rejected}), do: pill(:bad, gettext("Refused"))
  def answer(%{answer: :closed}), do: pill(:mute, gettext("Not needed any more"))

  defp pill(tone, label), do: tone |> Design.tone() |> Map.put(:label, label)

  @doc "Who answered it."
  @spec answered_by(CodingMessage.t()) :: String.t()
  def answered_by(%{answer: answer}) when answer in [nil, :closed], do: "–"
  def answered_by(%{person_text: name}), do: name || gettext("A person")

  @doc "The facts of a request in its drawer."
  @spec request_rows(CodingMessage.t(), CodingTask.t()) :: [{String.t(), String.t()}]
  def request_rows(request, task) do
    rows = [
      {gettext("Asked by"), TaskWords.worker(task)},
      {gettext("Task"), task.title},
      {gettext("Branch"), task.branch},
      {gettext("Covers"), if(request.wants == :yes, do: gettext("This one call"))},
      {gettext("Asked"), RunRows.ago(request.inserted_at)},
      {gettext("Answer"), answer(request).label},
      {gettext("Answered by"), answered_by(request)}
    ]

    Enum.reject(rows, fn {_name, value} -> is_nil(value) end)
  end
end
