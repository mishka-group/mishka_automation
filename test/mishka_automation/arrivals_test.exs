# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ArrivalsTest do
  @moduledoc """
  The day's limits on what people outside send (`MishkaAutomation.Arrivals`): the one card for all that
  waits, the site's own rows and the nightly trim. Runs that count at the same moment are in
  `MishkaAutomation.ArrivalsNodesTest`, the template that uses them in
  `MishkaAutomation.Scenarios.CheckIssuesTest`.
  """
  # The engine's jobs run in the test's own process.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.{Arrival, Arrivals}
  alias MishkaAutomation.Resources.Actions.TrimSignals

  setup :automation_site

  setup ctx, do: %{workflow: workflow!(ctx)}

  defp workflow!(ctx) do
    draft = %{
      "meta" => %{"name" => "Door"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "ask",
          "group" => "main",
          "type" => "approval",
          "name" => "Ask",
          "settings" => %{"prompt" => "Ask", "answered_by" => ["role:publisher"]}
        }
      ]
    }

    published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
  end

  # A run that waits, as the one that asked for what is held does.
  defp at(ctx) do
    run = start_run!(%{workflow_id: ctx.workflow.id, input: %{}}, opts(ctx))
    drain()
    %{site_id: ctx.site.id, workflow_id: ctx.workflow.id, run_id: run.id, step_id: "look"}
  end

  defp thing(name, writer, more \\ %{}),
    do: Map.merge(%{door: "chat", place: "shop", writer: writer, thing: name}, more)

  defp count!(at, thing, writer, place) do
    {:ok, {row, waiting}} = Arrivals.count(at, thing, %{writer: writer, place: place})
    {row.state, row.held_for, row.opens_card, waiting}
  end

  test "names any door, and one door's count is not another's, nor one place's", ctx do
    assert count!(at(ctx), thing("a", "ann"), 1, 9) == {:checked, nil, false, 0}
    assert count!(at(ctx), thing("a", "ann", %{door: "form"}), 1, 9) == {:checked, nil, false, 0}
    assert count!(at(ctx), thing("a", "ann", %{place: "help"}), 1, 9) == {:checked, nil, false, 0}
    assert count!(at(ctx), thing("b", "ann"), 1, 9) == {:held, :writer, true, 1}
  end

  test "a writer over their limit takes nobody else's count", ctx do
    count!(at(ctx), thing("a", "ann"), 1, 2)
    for n <- 1..3, do: count!(at(ctx), thing("#{n}", "ann"), 1, 2)
    assert count!(at(ctx), thing("b", "ben"), 1, 2) == {:checked, nil, false, 0}
    assert count!(at(ctx), thing("c", "cat"), 1, 2) == {:held, :place, true, 1}
  end

  test "an answer takes what waits with its own card alone, and gives the same again", ctx do
    first = at(ctx)
    count!(first, thing("a", "ann"), 1, 9)
    card = at(ctx)
    count!(card, thing("b", "ann"), 1, 9)
    count!(at(ctx), thing("c", "ann"), 1, 9)
    count!(at(ctx), thing("d", "ben"), 1, 9)
    count!(at(ctx), thing("e", "ben"), 1, 9)

    refute Arrivals.let_go?(card, thing("b", "ann"))
    # A run that opened no card answers for nothing.
    assert Arrivals.take(first, :let_go) == {:ok, []}

    for _again <- 1..2 do
      assert {:ok, taken} = Arrivals.take(card, :let_go)
      assert Enum.map(taken, & &1.thing) == ["b", "c"]
    end

    assert Arrivals.let_go?(card, thing("c", "ann"))
    refute Arrivals.let_go?(card, thing("e", "ben"))
    refute Arrivals.let_go?(card, thing("c", "ann", %{place: "help"}))
  end

  test "a site counts, takes and trims only its own", ctx do
    other = automation_site(%{})
    other = Map.put(other, :workflow, workflow!(other))
    [here, there] = for site <- [ctx, other], do: at(site)

    for at <- [here, there],
        do: assert(count!(at, thing("a", "ann"), 1, 1) == {:checked, nil, false, 0})

    refute Arrivals.let_go?(%{here | site_id: other.site.id}, thing("a", "ann"))
    assert Arrivals.take(%{here | site_id: other.site.id}, :let_go) == {:ok, []}

    count!(at(ctx), thing("b", "ann"), 1, 1)

    # What waits stays as long as its card may, 30 days more than the others.
    for {days, left} <- [{45, 1}, {61, 0}] do
      MishkaAutomation.Repo.query!(
        "UPDATE mishka_automation_arrivals SET inserted_at = now() - make_interval(days => $1)",
        [days]
      )

      TrimSignals.run(%{tenant: ctx.site.id}, [], %{})
      assert Ash.count!(Arrival, tenant: ctx.site.id, authorize?: false) == left
    end

    assert Ash.count!(Arrival, tenant: other.site.id, authorize?: false) == 1
  end
end
