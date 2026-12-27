# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.WordsTest do
  @moduledoc """
  Every value a row of the coding agents can hold has its words. The values are read from the
  resources, so one that is added there and has none fails here and not on the page.
  """

  use ExUnit.Case, async: true

  import MishkaCmsCore.Localized, only: [unmark: 1]

  alias Ash.Resource.Info
  alias MishkaAutomation.{CodingLine, CodingMachine, CodingMessage, CodingSubmit, CodingTask}

  alias MishkaAutomationWeb.Coding.{
    ChecksWords,
    JobWords,
    MachineChoices,
    MachineWords,
    TaskWords
  }

  @now ~U[2026-12-24 09:00:00.000000Z]

  defp values(resource, name) do
    %{constraints: constraints} =
      Info.attribute(resource, name) || Info.calculation(resource, name)

    Keyword.fetch!(constraints, :one_of)
  end

  defp said?(%{label: label}), do: said?(label)
  defp said?(text), do: is_binary(text) and text != ""

  test "an answer to a request" do
    for answer <- [nil | values(CodingMessage, :answer)],
        wants <- values(CodingMessage, :wants) do
      request = %CodingMessage{
        answer: answer,
        wants: wants,
        person_text: "Mona",
        inserted_at: @now
      }

      assert said?(JobWords.answer(request))
      assert said?(JobWords.answered_by(request))
      rows = JobWords.request_rows(request, %CodingTask{title: "Fix it", machine: nil})
      assert Enum.all?(rows, fn {name, value} -> said?(name) and said?(value) end)
    end
  end

  test "a state and a stage of a task" do
    for state <- values(CodingTask, :state),
        stage <- values(CodingTask, :stage),
        repository <- [nil, "octo-org/site"] do
      task = %CodingTask{state: state, stage: stage, repository: repository, machine: nil}
      assert said?(TaskWords.state(task))
      assert task |> TaskWords.column() |> TaskWords.column_name() |> said?()
      assert said?(TaskWords.who(task)) and said?(TaskWords.who(task, true))
      assert {_icon, _tone} = TaskWords.mark(task)
      stages = TaskWords.stages(task)
      assert stages != []
      assert Enum.all?(stages, &(said?(&1.name) and said?(&1.sub)))
    end

    for kind <- values(CodingTask, :kind) do
      task = %CodingTask{kind: kind}
      assert said?(JobWords.taken_over(task)) and said?(MachineWords.work(task))
    end
  end

  test "what a task cost, a small amount too" do
    for {cost, words} <- [
          {"0.0038", "<$0.01, as its machine says"},
          {"1.234", "$1.23, as its machine says"},
          {"0", "its agent does not say"}
        ] do
      task = %CodingTask{cost: Decimal.new(cost)}
      assert task |> JobWords.cost() |> unmark() == words
    end
  end

  test "who wrote to an agent: a person, or its workflow when a step sent the work back" do
    who =
      &JobWords.speaker(%CodingMessage{from: &1, person_text: nil}, %CodingTask{}, %{id: "me"})

    assert %{who: "A person", side: :person} = who.(:person)
    assert %{who: "The workflow", side: :site} = who.(:workflow)
  end

  test "a line of a log" do
    for tag <- values(CodingLine, :tag) do
      line = %CodingLine{tag: tag, turn: 0, inserted_at: @now}
      assert said?(TaskWords.line_mark(line)) and said?(TaskWords.line_class(line))
      assert said?(JobWords.speaker(line, %CodingTask{machine: nil}, %{id: "me"}).who)
    end
  end

  test "a kind and a state of a machine" do
    for kind <- values(CodingMachine, :kind), state <- values(CodingMachine, :state) do
      machine = %CodingMachine{
        kind: kind,
        state: state,
        agent: "codex",
        agents: [],
        boxes: [],
        at_once: 1,
        wait_hours: 2,
        seen_at: @now,
        code_ends_at: @now,
        owner_text: nil,
        key_name: nil
      }

      assert said?(MachineWords.state(machine)) and said?(MachineWords.kind(machine))
      assert said?(MachineWords.icon(machine)) and said?(MachineWords.line(machine))
      assert said?(MachineWords.load(machine)) and said?(MachineWords.seen(machine))
      assert Enum.all?(MachineWords.tags(machine), &said?/1)
      assert Enum.all?(MachineWords.facts(machine), fn {_name, value} -> said?(value) end)
      assert Enum.all?(MachineWords.rules(machine), fn {_name, value, _tone} -> said?(value) end)
    end

    for hours <- values(CodingMachine, :hours),
        do: assert(said?(MachineChoices.hours_text(hours)))
  end

  test "a state of a round of checks" do
    for state <- values(CodingSubmit, :state),
        result <- [nil, "passed", "failed", "no_result"],
        working <- [:writing, :checking] do
      results = if result, do: [%{"key" => "test", "at" => "head", "state" => result}], else: []
      round = %CodingSubmit{state: state, wanted: ["test"], results: results, subjects: []}
      rows = ChecksWords.rows(%CodingTask{state: working, checks: []}, round)
      assert Enum.all?(rows, &(&1 |> ChecksWords.result() |> said?()))
      assert [%{title: _title} | _more] = ChecksWords.evidence(round)
      assert said?(ChecksWords.files(round))
    end
  end
end
