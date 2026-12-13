# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.ServerNumbersTest do
  @moduledoc """
  What the hub page's Servers table draws for each server (design board Hub): the calls of each of
  the last 24 hours and the usual wait, counted from the call log in one read for every server
  (`MishkaAutomation.Hub.Numbers.inside/3`, `outside/3`). A server's bar holds the calls of its own
  tools in that hour; another site's calls and calls older than 24 hours never count.
  """
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.Hub.Numbers
  alias MishkaAutomation.HubCall

  @now ~U[2026-12-13 10:30:00Z]

  setup do
    %{site: create_site!(), other: create_site!()}
  end

  defp call!(site, tool, at, ms \\ 10) do
    Ash.Seed.seed!(HubCall, %{
      site_id: site.id,
      group: "all",
      tool: tool,
      outcome: :ok,
      ms: ms,
      inserted_at: at
    })
  end

  # The last bar is the hour of `@now`; the first is 23 hours before it.
  defp hour(ago), do: @now |> DateTime.add(-ago, :hour) |> Map.put(:minute, 5)

  @owners %{"blog:post:read" => :blog, "blog:post:create" => :blog, "docs:page:read" => :docs}

  test "a server with N calls in hour H shows N in that bar and none in the others", ctx do
    for _n <- 1..3, do: call!(ctx.site, "blog:post:read", hour(2))
    call!(ctx.site, "blog:post:create", hour(2))
    call!(ctx.site, "blog:post:read", hour(0))

    assert {:ok, %{blog: blog}} = Numbers.inside(ctx.site.id, @owners, @now)
    assert length(blog.bars) == 24
    assert Enum.at(blog.bars, 21) == 4
    assert Enum.at(blog.bars, 23) == 1
    assert Enum.sum(blog.bars) == 5 and blog.calls == 5
  end

  test "each server keeps its own calls, and a tool no server owns is left out", ctx do
    call!(ctx.site, "blog:post:read", hour(1))
    call!(ctx.site, "docs:page:read", hour(1))
    call!(ctx.site, "docs:page:read", hour(1))
    call!(ctx.site, "nobody:owns:this", hour(1))

    assert {:ok, %{blog: blog, docs: docs} = all} = Numbers.inside(ctx.site.id, @owners, @now)
    assert {blog.calls, docs.calls} == {1, 2}
    assert map_size(all) == 2
  end

  test "another site's calls and calls older than 24 hours never count", ctx do
    call!(ctx.site, "blog:post:read", hour(3))
    call!(ctx.other, "blog:post:read", hour(3))
    call!(ctx.other, "blog:post:read", hour(3))
    call!(ctx.site, "blog:post:read", hour(24))
    call!(ctx.site, "blog:post:read", DateTime.add(@now, -3, :day))

    assert {:ok, %{blog: %{calls: 1, bars: bars}}} = Numbers.inside(ctx.site.id, @owners, @now)
    assert Enum.at(bars, 20) == 1
    assert Enum.sum(bars) == 1
  end

  test "the usual wait is the median of the timed calls, and nil when none was timed", ctx do
    for ms <- [10, 500, 30], do: call!(ctx.site, "blog:post:read", hour(1), ms)
    call!(ctx.site, "docs:page:read", hour(1), nil)

    assert {:ok, %{blog: %{usual_ms: 30}, docs: %{usual_ms: nil}}} =
             Numbers.inside(ctx.site.id, @owners, @now)
  end

  test "an outside server's calls are those of its prefix, each prefix on its own", ctx do
    call!(ctx.site, "outside:issues:list", hour(0), 200)
    call!(ctx.site, "outside:issues:close", hour(0), 400)
    call!(ctx.site, "outside:billing:list", hour(5))
    call!(ctx.other, "outside:issues:list", hour(0))
    call!(ctx.site, "blog:post:read", hour(0))

    assert {:ok, %{"issues" => issues, "billing" => billing} = all} =
             Numbers.outside(ctx.site.id, ["issues", "billing", "idle"], @now)

    assert {issues.calls, issues.usual_ms} == {2, 300}
    assert Enum.at(issues.bars, 23) == 2
    assert billing.calls == 1 and Enum.at(billing.bars, 18) == 1
    refute Map.has_key?(all, "idle")
  end

  test "all sites have nothing to count, and the read is one query however many servers", ctx do
    assert {:ok, %{}} == Numbers.inside(nil, @owners, @now)
    assert {:ok, %{}} == Numbers.outside(nil, ["issues"], @now)

    call!(ctx.site, "blog:post:read", hour(1))
    {{:ok, _few}, few} = queries(fn -> Numbers.inside(ctx.site.id, @owners, @now) end)
    for n <- 1..6, do: call!(ctx.site, "docs:page:read", hour(n))
    {{:ok, _many}, many} = queries(fn -> Numbers.inside(ctx.site.id, @owners, @now) end)

    assert length(few) == 1 and length(many) == 1
  end
end
