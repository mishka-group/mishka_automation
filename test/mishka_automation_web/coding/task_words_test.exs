# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.TaskWordsTest do
  use ExUnit.Case, async: true

  alias MishkaAutomation.CodingTask
  alias MishkaAutomationWeb.Coding.TaskWords

  doctest TaskWords

  test "a task without a repository says so, and leaves out what it has not" do
    task = %CodingTask{repository: nil, branch: nil, number: nil, source: "a workflow"}
    assert {TaskWords.short(nil), TaskWords.about(task)} == {"No repository", "No repository"}
    assert TaskWords.meta(task) == "A workflow"
  end

  test "a task that was done when its run was stopped is said to be stopped" do
    task = %CodingTask{state: :done, stage: :review, repository: "shop/site"}
    assert {TaskWords.state(task).label, TaskWords.who(task)} == {"Done", "Done"}

    stopped = %{task | run_stopped?: true}
    assert {TaskWords.state(stopped).label, TaskWords.who(stopped)} == {"Stopped", "Stopped"}
    assert TaskWords.mark(stopped) == {"dots", :mute}
    assert TaskWords.column(stopped) == :ended
  end

  test "the line of a task starts as a sentence, and spells a name as it is" do
    said =
      &TaskWords.meta(
        struct(CodingTask, Map.merge(%{kind: :factory, source: "written by hand"}, &1))
      )

    assert said.(%{}) == "Written by hand"
    assert said.(%{repository: "shop/site"}) == "shop/site · written by hand"
    assert said.(%{source: "https://example.com/1"}) == "https://example.com/1"
    assert said.(%{kind: :step, source: "nightly report"}) == "nightly report"

    task = %CodingTask{kind: :factory, source: "issue 7", repository: "shop/site"}
    assert TaskWords.from(task) == "Issue 7 · shop/site"
  end
end
