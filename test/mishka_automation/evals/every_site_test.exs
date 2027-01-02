# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.EverySiteTest do
  @moduledoc """
  The packs of every site together (#420): what each changed, the packs they made, and the checks that
  need a look, with two sites that both have them, from real runs.
  """
  # `queries/1` and the hooks are global, and the limits stand in the app's config.
  use MishkaAutomation.Test.Case, async: false

  doctest MishkaAutomation.Evals.EverySite

  alias MishkaAutomation.{CheckPack, Finding, Scope}
  alias MishkaAutomation.Evals.{CheckHealth, CheckSpend, EverySite, PackGates, Packs}

  @bare ~s(<img src="/a.webp">)

  setup do
    [one, two] = for _ <- 1..2, do: %{} |> automation_site() |> Map.new()
    %{one: one, two: two}
  end

  defp run!(ctx, times) do
    draft = %{
      "meta" => %{"name" => "Write it"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "write", "name" => "Write"}],
      "steps" => [
        %{
          "id" => "write",
          "group" => "write",
          "type" => "data.transform",
          "name" => "Write",
          "settings" => %{"set" => %{"text" => @bare}},
          "checks" => [Packs.ref("content", "light")]
        }
      ]
    }

    project = create_project!(opts(ctx))
    workflow = published_workflow!(%{project_id: project.id, draft: draft}, opts(ctx))
    for _ <- 1..times, do: start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()
  end

  defp limits!(limits) do
    Application.put_env(:mishka_automation, CheckHealth, limits)
    on_exit(fn -> Application.delete_env(:mishka_automation, CheckHealth) end)
  end

  defp set!(ctx, id, given) do
    {:ok, pack} = Packs.row("content", ctx.admin)
    given = Map.merge(%{check_id: id, reason: "Old pages."}, given)
    {:ok, pack} = Scope.update(pack, :set_check, given, ctx.admin)
    pack
  end

  defp off!(pack, ctx) do
    {:ok, pack} = Scope.update(pack, :ask_switch_off, %{reason: "It moves."}, ctx.admin)
    Ash.update!(pack, %{check_id: "*", yes: true}, action: :check_agreed, authorize?: false)
  end

  defp made!(ctx, name) do
    {:ok, pack} = Scope.create(CheckPack, :make, %{name: name}, ctx.admin, ctx.site.id)
    pack
  end

  test "a pack says on how many sites each of its checks is on", ctx do
    content = Packs.brought(["content"])["content"]
    alt = Enum.find(content.checks, &(&1.id == "text.alt_text"))
    links = Enum.find(content.checks, &(&1.id == "text.links"))

    assert %{"content" => %{sites: sites, off: 0, added: 0} = spread} =
             EverySite.spread([content])

    assert EverySite.on(spread, alt, :light) == sites

    set!(ctx.one, "text.alt_text", %{from: :strict})
    set!(ctx.two, "text.links", %{when_fails: :note})
    off!(set!(ctx.two, "text.spelling", %{from: :strict}), ctx.two)

    {%{"content" => spread}, tables} = queries(fn -> EverySite.spread([content]) end)

    assert %{sites: ^sites, off: 1} = spread
    assert EverySite.on(spread, alt, :light) == sites - 2
    assert EverySite.on(spread, alt, :strict) == sites - 1
    assert EverySite.on(spread, links, :standard) == sites - 1
    assert spread.checks["text.links"].note == 1
    assert Enum.count(tables) <= 2
  end

  test "the packs sites made stand with their site, a page at a time and by their words", ctx do
    for n <- 1..3, do: made!(ctx.one, "Shop rules #{n}")
    other = made!(ctx.two, "Blog voice")
    two = ctx.two.site.id

    assert %{rows: [%{site_id: ^two, pack: %{name: "Blog voice"}}, _next], count: 4} =
             EverySite.made(nil, 1, 2)

    assert %{rows: [_third, _last], count: 4} = EverySite.made(nil, 2, 2)
    assert %{rows: [%{pack: %{key: key}}], count: 1} = EverySite.made("voice blog", 1, 9)
    assert key == other.key
    assert EverySite.site_of(other.key) == two
    assert EverySite.site_of("content") == nil
    assert EverySite.added() == 0
  end

  test "one pack as each site has it is one read", ctx do
    set!(ctx.one, "text.alt_text", %{from: :strict})
    ids = [ctx.one.site.id, ctx.two.site.id]
    {packs, ["mishka_automation_check_packs"]} = queries(fn -> EverySite.at("content", ids) end)

    from = fn ctx ->
      Enum.find(packs[ctx.site.id].checks, &(&1.id == "text.alt_text")).from
    end

    assert from.(ctx.one) == :strict
    assert from.(ctx.two) != :strict
  end

  test "a check that needs a look on two sites stands once for each, as each has set it", ctx do
    limits!(findings: 1, overruled_share: 0.5, never_asked: 2)
    run!(ctx.one, 2)
    run!(ctx.two, 3)

    for of <- [ctx.one, ctx.two], finding <- Ash.read!(Finding, opts(of)) do
      {:ok, _known} = Scope.update(finding, :know, %{why: "An old page."}, of.admin)
    end

    overruled = fn ->
      for %{flag: :overruled, check: %{id: "text.alt_text"}} = care <- EverySite.care(),
          do: {care.site_id, care.numbers.asked}
    end

    assert Enum.sort(overruled.()) == Enum.sort([{ctx.one.site.id, 2}, {ctx.two.site.id, 3}])

    set!(ctx.one, "text.alt_text", %{when_fails: :note})
    assert overruled.() == [{ctx.two.site.id, 3}]

    {_care, tables} = queries(fn -> EverySite.care() end)
    assert Enum.count(tables) == 4

    month = CheckHealth.month(Packs.shipped(), nil)
    assert %{asked: 5, failed: 5} = month[{"content", "text.alt_text"}]
    one = CheckSpend.month(ctx.one.site.id)
    assert CheckSpend.month(nil).asked > one.asked

    places = [{ctx.one.site.id, "content"}, {ctx.two.site.id, "content"}]
    gates = PackGates.across(places)
    assert [2, 3] == for(place <- places, do: length(gates[place].gates))
    assert Packs.used(["content"], nil) == %{"content" => 2}
  end
end
