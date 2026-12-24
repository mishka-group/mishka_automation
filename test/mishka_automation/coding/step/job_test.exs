# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Step.JobTest do
  @moduledoc "The task of a step as text; what it does in a run is in `MishkaAutomation.Coding.Step.SessionTest`."
  use ExUnit.Case, async: true

  alias MishkaAutomation.Coding.Step.Job

  doctest Job, import: true

  test "a title is the first line with words" do
    assert Job.title("\n  \n  Write it down \nmore") == "Write it down"
    assert "   " |> Job.title() |> is_binary()
  end

  test "a long first line is cut after a word" do
    title =
      Job.title(
        "Read every row of the list, trim its spaces and fix the capital letters of each name."
      )

    assert title ==
             "Read every row of the list, trim its spaces and fix the capital letters of each…"

    assert "x" |> String.duplicate(200) |> Job.title() |> String.length() == 81
  end
end
