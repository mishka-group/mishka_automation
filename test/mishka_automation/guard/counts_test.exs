# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Guard.CountsTest do
  @moduledoc """
  The counts of a day (`MishkaAutomation.Guard.Counts`): a limit is never passed on one server, servers add up through the rows,
  a stranger with a new name each time fills no memory, and a day that is over is dropped whole.
  """
  # The table and its options are the node's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Guard.{Counts, Limits}
  alias MishkaAutomation.{GuardCount, SiteClock}

  setup do
    site = create_site!()
    %{site: site, door: {site.id, Ash.UUID.generate()}}
  end

  defp of({site_id, door}, name), do: {site_id, door, name}

  defp rows(ctx) do
    GuardCount
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    |> Map.new(&{&1.name, &1.count})
  end

  # What another server wrote of the same door.
  defp elsewhere(ctx, name, count) do
    {site_id, door} = ctx.door

    GuardCount
    |> Ash.Changeset.for_create(
      :add,
      %{door: door, name: name, day: SiteClock.today(site_id), count: count},
      tenant: site_id,
      context: %{private: %{ash_oban?: true}}
    )
    |> Ash.create!()
  end

  defp with_options(options) do
    kept = Application.get_env(:mishka_automation, Counts, [])
    Application.put_env(:mishka_automation, Counts, Keyword.merge(kept, options))
    on_exit(fn -> Application.put_env(:mishka_automation, Counts, kept) end)
  end

  test "a limit lets in as many as it says, however many come at once, and 0 lets in all", ctx do
    one = of(ctx.door, "one")

    taken =
      1..40
      |> Task.async_stream(fn _ -> Counts.up(one, 15) end, max_concurrency: 8)
      |> Enum.count(&match?({:ok, {:ok, _count}}, &1))

    assert taken <= 15
    assert Counts.total(one) == taken

    assert for(_ <- 1..30, do: Counts.up(of(ctx.door, "two"), 0))
           |> Enum.all?(&match?({:ok, _}, &1))

    assert {:ok, _} = Counts.up(of(ctx.door, "three"), 1)
    assert :over == Counts.up(of(ctx.door, "three"), 1)
    :ok = Counts.back(of(ctx.door, "three"))
    assert {:ok, 1} = Counts.up(of(ctx.door, "three"), 1)
  end

  test "it asks no query after the first of the day", ctx do
    {_, first} = queries(fn -> Counts.up(of(ctx.door, "one"), 5) end)
    assert first == ["mishka_automation_guard_counts"]

    {_, more} = queries(fn -> for n <- 1..5, do: Counts.up(of(ctx.door, "w#{n}"), 5) end)
    assert more == []
  end

  test "the servers add up, and what was written is not written again", ctx do
    elsewhere(ctx, "all", 7)
    assert {:ok, 8} = Counts.up(of(ctx.door, "all"), 20)
    assert {:ok, 1} = Counts.up(of(ctx.door, "nina"), 20)

    elsewhere(ctx, "nina", 4)
    elsewhere(ctx, "all", 2)
    :ok = Counts.flush()
    assert %{"all" => 10, "nina" => 5} = rows(ctx)
    assert Counts.total(of(ctx.door, "nina")) == 5
    assert Counts.total(of(ctx.door, "all")) == 10

    :ok = Counts.flush()
    assert %{"all" => 10, "nina" => 5} = rows(ctx)
  end

  test "money the other servers spent is learned with any count of the door", ctx do
    assert {:ok, 1} = Counts.up(of(ctx.door, "all"), 20)
    elsewhere(ctx, "money", 900)
    :ok = Counts.flush()
    assert Counts.total(of(ctx.door, "money")) == 900
  end

  test "names after the most a door keeps share one count", ctx do
    with_options(names: 3)
    for n <- 1..3, do: assert({:ok, 1} = Counts.up(of(ctx.door, "w#{n}"), 2))

    assert {:ok, 1} = Counts.up(of(ctx.door, "w4"), 2)
    assert {:ok, 2} = Counts.up(of(ctx.door, "w5"), 2)
    assert :over = Counts.up(of(ctx.door, "w6"), 2)
    assert {:ok, 2} = Counts.up(of(ctx.door, "w1"), 2)
    assert {:ok, _} = Counts.up(of(ctx.door, "all"), 2)

    :ok = Counts.flush()
    assert ctx |> rows() |> Map.keys() |> Enum.sort() == ~w(all held money others w1 w2 w3)
  end

  test "the texts a door keeps are bounded of their own", ctx do
    with_options(names: 2)
    assert Counts.few?(of(ctx.door, "a"), 1)
    refute Counts.few?(of(ctx.door, "a"), 1)
    assert Counts.few?(of(ctx.door, "b"), 1)
    for n <- 1..3, do: assert(Counts.few?(of(ctx.door, "c#{n}"), 1))
    assert Counts.few?(of(ctx.door, "c1"), 1)
  end

  test "a day that is over is dropped whole", ctx do
    {site_id, door} = ctx.door
    Counts.up(of(ctx.door, "one"), 5)
    Counts.few?(of(ctx.door, "text"), 5)
    assert Counts.first?(of(ctx.door, "card"))
    refute Counts.first?(of(ctx.door, "card"))
    assert kept(site_id, door) > 0

    :ok = Counts.flush()
    :ok = Counts.forget(Date.add(Date.utc_today(), 1))
    assert kept(site_id, door) > 0
    :ok = Counts.forget(Date.add(Date.utc_today(), 4))
    assert kept(site_id, door) == 0
  end

  defp kept(site_id, door) do
    Counts
    |> :ets.tab2list()
    |> Enum.count(fn row ->
      case elem(row, 0) do
        {_kind, key} when is_tuple(key) -> elem(key, 0) == site_id and elem(key, 1) == door
        _other -> false
      end
    end)
  end

  test "a writer is one hash on a site and another on the next", ctx do
    other = create_site!()
    hash = Limits.writer(ctx.site.id, "Nina@Example.com ")
    assert hash == Limits.writer(ctx.site.id, "nina@example.com")
    refute hash == Limits.writer(other.id, "nina@example.com")
    refute hash =~ "nina"
    assert Limits.writer(ctx.site.id, "  ") == nil
    assert Limits.writer(ctx.site.id, %{}) == nil
  end
end
