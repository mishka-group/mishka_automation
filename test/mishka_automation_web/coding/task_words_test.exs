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
    assert TaskWords.meta(task) == "a workflow"
  end
end
