# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.TaskWordsTest do
  @moduledoc "What the pages say of a coding task (#40): its column on the floor and its stages."

  use ExUnit.Case, async: true

  alias MishkaAutomation.CodingTask
  alias MishkaAutomationWeb.Coding.TaskWords

  doctest TaskWords

  test "every state of a task has a column and a pill" do
    for state <- [:ready] ++ CodingTask.held() ++ CodingTask.ended() do
      assert TaskWords.column(%{state: state}) in TaskWords.columns()
      assert %{label: label} = TaskWords.state(%{state: state})
      assert label != ""
    end
  end
end
