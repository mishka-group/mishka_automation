# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.AudienceCoversTest do
  use MishkaAutomation.Test.Case, async: true
  use ExUnitProperties

  require Ash.Query

  alias MishkaAutomation.Decisions.Audience
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @segments [
    "a",
    "b",
    "*",
    "",
    "a*",
    "*a",
    "x.y",
    "%",
    "_",
    "(",
    ")",
    "?",
    "\\",
    "[a]",
    "$",
    "^",
    "+",
    "{1}",
    "|",
    "a b"
  ]

  setup do
    site = create_site!()

    wait =
      Ash.Seed.seed!(MishkaAutomation.Wait, %{site_id: site.id, step_id: "x", kind: :decision})

    %{wait: wait}
  end

  # The database's answer for each pair, in one query: one calculation of the row per pair.
  defp in_sql(pairs, wait) do
    query =
      pairs
      |> Stream.with_index()
      |> Enum.reduce(Ash.Query.filter(MishkaAutomation.Wait, id == ^wait.id), fn {{held,
                                                                                   required}, i},
                                                                                 query ->
        Ash.Query.calculate(query, :"c#{i}", :boolean, Audience.covers(held, required))
      end)

    [row] = Ash.read!(query, authorize?: false, tenant: wait.site_id)
    for i <- 0..(length(pairs) - 1), do: row.calculations[:"c#{i}"]
  end

  defp name,
    do:
      @segments
      |> StreamData.member_of()
      |> StreamData.list_of(min_length: 1, max_length: 6)
      |> StreamData.map(&Enum.join(&1, ":"))

  property "covers in SQL answers as the CMS's checks do", %{wait: wait} do
    check all(
            pairs <- StreamData.list_of(StreamData.tuple({name(), name()}), length: 10),
            max_runs: 1000
          ) do
      for {{held, required}, covers?} <- Enum.zip(pairs, in_sql(pairs, wait)) do
        assert covers? == AccessPermissions.covers?(held, required),
               "#{inspect(held)} covers #{inspect(required)}"
      end
    end
  end

  test "a whole-segment wildcard covers one segment in the middle and the rest at the end", %{
    wait: wait
  } do
    pairs = [
      {"*", "admin:dashboard:automation:decision"},
      {"admin:*", "admin:dashboard:automation:*"},
      {"admin:dashboard:*", "admin:api:automation:decision"},
      {"x:*:z", "x:a:z"},
      {"x:*:z", "x:a:b:z"},
      {"a*", "ab"},
      {"admin:*", "admin"},
      {"a_b:c", "axb:c"}
    ]

    assert in_sql(pairs, wait) == [true, true, false, true, false, false, false, false]
  end
end
