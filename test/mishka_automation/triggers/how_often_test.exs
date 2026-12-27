# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.HowOftenTest do
  @moduledoc """
  A schedule asked in words is the cron line it was before it was asked, whatever the line, and
  says when it starts next on its own clock.
  """
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.SiteClock
  alias MishkaAutomation.Triggers.HowOften

  doctest HowOften

  defp note(settings), do: settings |> HowOften.asked() |> HowOften.note(nil) |> unmarked()

  test "a line read into words and written back is the same line" do
    for line <- [
          "*/15 * * * *",
          "0 * * * *",
          "0 2 * * *",
          "7 23 * * *",
          "45 9 * * 0",
          "0 9 * * 1-5",
          "0 9 1 * *",
          "* * * * *"
        ] do
      settings = %{"cron" => line, "timezone" => "Asia/Dubai", "missed" => "skip"}
      assert settings |> HowOften.asked() |> HowOften.kept() == settings
    end
  end

  test "a line of one's own starts as the line the words made" do
    was = %{"how_often" => "week", "weekday" => "5", "at" => "17:30"}

    assert %{"how_often" => "cron"} |> HowOften.filled(was) |> HowOften.kept() == %{
             "cron" => "30 17 * * 5"
           }
  end

  test "a time that is none changes no line" do
    for at <- ["25:00", "nine", nil, "9"] do
      settings = %{"how_often" => "day", "at" => at, "cron" => "0 9 * * *"}
      assert %{"cron" => "0 " <> _rest} = HowOften.kept(settings)
    end
  end

  test "a minute that is no quarter stays among the times" do
    assert "03:07" in HowOften.times("03:07")
    assert length(HowOften.times()) == 96
  end

  test "the note names the next three starts in the zone, and how a line is written" do
    dubai = note(%{"cron" => "30 9 * * *", "timezone" => "Asia/Dubai"})
    assert dubai =~ "Next starts (#{SiteClock.zone_name("Asia/Dubai")}):"
    assert length(String.split(dubai, "9:30")) == 4

    assert note(%{"cron" => "0 9 1 * *"}) =~ "0 9 * * 1 is every Monday at 09:00"
    assert note(%{"cron" => "not one"}) =~ "names no time to start at yet"
    assert note(%{}) == "Pick how often it starts."
  end
end
