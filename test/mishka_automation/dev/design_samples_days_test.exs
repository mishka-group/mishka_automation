# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Dev.DesignSamplesDaysTest do
  @moduledoc """
  The design seed's days before today hold a day of the board's runs whatever the hour it runs
  at: today always holds all of the board's runs, so a fill just after midnight once wrote a week
  of 27,000 to 52,000 runs a day.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Dev.DesignSamples

  @midnight ~U[2026-12-09 00:00:00Z]

  for hour <- [0, 1, 3, 9, 12, 18, 21, 23] do
    test "a fill at #{hour}:30 writes each whole day before today in the design's range" do
      now = DateTime.add(@midnight, unquote(hour) * 3600 + 1800, :second)
      [_partial | whole] = now |> DesignSamples.runs_per_day(@midnight, 7) |> Enum.sort()
      today = DesignSamples.board().today.runs

      assert length(whole) == 6

      for {date, runs} <- whole do
        assert runs in div(today, 2)..div(today * 5, 4),
               "#{date} holds #{runs} runs, against #{today} today"
      end
    end
  end
end
