# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.ShareTest do
  @moduledoc "Which run takes the version with a share of them, and what its counts allow to be said (#342)."
  use ExUnit.Case, async: true

  import MishkaCmsCore.Localized, only: [unmark: 1]

  alias MishkaAutomation.Learning.Share

  test "of many ids about the share is picked, and the same id always the same way" do
    ids = for n <- 1..1000, do: Ash.UUIDv7.bingenerate() |> Ecto.UUID.load!() |> then(&{n, &1})

    for {share, least, most} <- [{5, 20, 90}, {50, 420, 580}] do
      picked = for {n, id} <- ids, Share.picked?(id, share), do: n
      assert length(picked) in least..most
      assert picked == for({n, id} <- ids, Share.picked?(id, share), do: n)
    end
  end

  defp counts(good, of, live_good, live_of) do
    count = %{started: of, ended: of, well: good, failed: 0, held: 0}
    more = %{answered: 0, approved: 0, wrong: 0}
    its = Map.merge(count, more)
    %{its: its, live: %{its | started: live_of, ended: live_of, well: live_good}}
  end

  defp says(good, of, live_good, live_of),
    do: good |> counts(of, live_good, live_of) |> Share.says() |> unmark()

  test "it says nothing of luck before twenty runs of it" do
    assert says(4, 4, 70, 76) == "4 of 80 runs so far, too few to tell."
    assert says(0, 19, 380, 381) == "19 of 400 runs so far, too few to tell."

    assert says(10, 20, 380, 400) =~
             "10 of its 20 runs went well, 380 of 400 of the live version's. It is worse, and that is unlikely to be luck."

    assert says(30, 31, 340, 400) =~ "It looks better, but 31 runs cannot prove it."
  end

  test "how long twenty runs take is said in days, months or years" do
    assert unmark(Share.pace(9)) =~ "20 runs of it take about 9 days"
    assert unmark(Share.pace(90)) =~ "about 3 months"
    assert unmark(Share.pace(1000)) =~ "about 3 years"
    assert Share.pace(:never) =~ "no run in the last 30 days"
    assert Enum.map([60, 61, :never], &Share.long?/1) == [false, true, true]
  end
end
