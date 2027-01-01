# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.ErrandTest do
  @moduledoc """
  The step "Give to a team" (#58, `MishkaAutomation.Bots.Step.GiveToTeam`) in whole runs: the team's answer goes on to
  the next step, one item for a step whatever runs it twice, and the step ends as its item does, or its item with it.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.BotDesk

  require Ash.Query

  alias MishkaAutomation.{Bot, BotItem, Run, Scope, Wait}
  alias MishkaAutomation.Bots.{Errand, Handoffs, Wakes}
  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Guard.Words
  alias MishkaAutomation.Test.AI

  setup :site
  setup :automation_site
  setup :desk

  setup ctx do
    team = team!(ctx, name: "Desk", lead_name: "Lead")
    %{team: team, lead: Ash.get!(Bot, now(team).lead_id, tenant: team.site_id, authorize?: false)}
  end

  defp start!(ctx, settings \\ %{}) do
    draft = %{
      "meta" => %{"name" => "Letters"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "ask",
          "type" => "team.give",
          "name" => "Ask",
          "group" => "main",
          "settings" =>
            Map.merge(
              %{"team_id" => ctx.team.id, "text" => "Answer {{input.who}} about refunds."},
              settings
            )
        }
      ]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    start_run!(%{workflow_id: workflow.id, input: %{"who" => "Mona"}}, opts(ctx))
  end

  # The run's own part: the team does nothing yet.
  defp asks(run) do
    drain(except: [:automation])
    run
  end

  defp items(ctx),
    do: BotItem |> Ash.Query.sort(id: :asc) |> Ash.read!(tenant: ctx.site.id, authorize?: false)

  defp reload(ctx, run), do: MishkaAutomation.get_run!(run.id, opts(ctx))
  defp output(run), do: run.data["steps"]["ask"]
  defp act!(item, action, params, person), do: Scope.update(now(item), action, params, person)

  test "gives the team an item for whom the run acts for, and hands its answer on", ctx do
    run = ctx |> start!() |> asks()
    assert %{state: :waiting} = reload(ctx, run)

    assert [%{kind: :work, text: "Answer Mona about refunds.", touched: [], chain: 1} = item] =
             items(ctx)

    assert {item.bot_id, item.team_id, item.from_id} == {ctx.lead.id, ctx.team.id, ctx.admin.id}
    id = item.id
    assert %{^id => %{text: text}} = Errand.told([id], ctx.site.id)
    assert unmarked(text) == "The team Desk has it."

    searches(ctx)
    answers(ctx, "Fourteen days.", [ctx.address])
    drain()

    assert %{state: :succeeded} = run = reload(ctx, run)

    assert %{
             "outcome" => "answered",
             "output" => %{"answer" => "Fourteen days.", "bot" => "Lead", "notes" => [address]}
           } = output(run)

    assert address == ctx.address
    assert told() =~ "The workflow"
    assert %{read_at: %DateTime{}} = now(item)
    # Its step hears it, not the bell of whom it acts for.
    assert [] = notices(ctx.admin)

    wake = Ash.get!(Run, now(item).run_id, action: :read_any, authorize?: false)
    assert wake.signal_depth == 1
  end

  test "a person who closes it, and a bot with no answer, end the step so", ctx do
    run = ctx |> start!() |> asks()
    [item] = items(ctx)
    {:ok, _closed} = act!(item, :close, %{}, ctx.admin)
    drain()
    assert %{"outcome" => "closed"} = ctx |> reload(run) |> output()

    run = ctx |> start!() |> asks()
    for _try <- 1..3, do: AI.expect_call(ctx.stand_in, {:error, 400})
    drain()
    assert %{"outcome" => "failed", "output" => %{"why" => why}} = ctx |> reload(run) |> output()
    assert why != ""
  end

  test "one that is not answered in time ends", ctx do
    run = ctx |> start!(%{"hours" => 2}) |> asks()
    [item] = items(ctx)
    Ash.Seed.update!(now(item), %{inserted_at: DateTime.add(DateTime.utc_now(), -3, :hour)})

    [wait] =
      Wait
      |> Ash.Query.filter(purpose == :outside and state == :open)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    wait
    |> Ash.Changeset.for_update(:expire, %{}, tenant: ctx.site.id, authorize?: false)
    |> Ash.update!()

    drain(except: [:automation])
    assert %{"outcome" => "late"} = ctx |> reload(run) |> output()
    assert %{state: :closed, run_id: nil} = now(item)
  end

  test "a run that is stopped lets its item go", ctx do
    run = ctx |> start!() |> asks()
    [item] = items(ctx)
    MishkaAutomation.cancel_run!(reload(ctx, run), %{reason: "Not needed"}, opts(ctx))
    drain()
    assert %{state: :closed, note: "Its run was stopped."} = now(item)
  end

  test "a step that runs twice gives it once, and a chain too deep gives nothing", ctx do
    context = %{
      site_id: ctx.site.id,
      scope: "run:1",
      step_id: "ask",
      visit: 1,
      actor: ctx.admin,
      started_by_kind: :person,
      run_id: nil,
      origin: nil
    }

    {:ok, first} = Errand.open(ctx.team.id, "Do it.", context)
    {:ok, again} = Errand.open(ctx.team.id, "Do it.", context)
    assert first.id == again.id

    deep = %{
      workflow_id: Ash.UUID.generate(),
      run_id: Ash.UUID.generate(),
      depth: Origin.limit(ctx.site.id)
    }

    assert {:error, %{retryable: false}} =
             Errand.open(ctx.team.id, "Do it.", %{context | visit: 2, origin: deep})

    assert {:error, %{retryable: false}} =
             Errand.open(ctx.team.id, "Do it.", %{context | visit: 3, actor: nil})
  end

  test "a stranger's words make its tools ask first, in each part of it too", ctx do
    bot!(ctx, %{name: "Checker", job: "Checks.", team_id: ctx.team.id})

    {:ok, item} =
      Errand.open(ctx.team.id, "Do it.", %{
        site_id: ctx.site.id,
        scope: "run:1",
        step_id: "ask",
        visit: 1,
        actor: ctx.admin,
        run_id: nil,
        origin: %{
          workflow_id: Ash.UUIDv7.generate(),
          run_id: Ash.UUIDv7.generate(),
          depth: 0,
          touched: [Words.mark("http", "mona", "read"), Words.mark("webhook", nil, nil, "Shop")]
        }
      })

    assert %{touched: [stranger, trusted] = marks, chain: chain} = item
    assert stranger == Words.mark("team.give")
    assert trusted == Words.mark("team.give", nil, nil, "Shop")
    {:ok, item} = Wakes.begin(item)
    {:ok, _waits} = Handoffs.hand_on(item, ["Checker: Check it."], nil)
    assert [_item, %{kind: :handoff, touched: ^marks, chain: ^chain, step_key: nil}] = items(ctx)
  end

  test "what the team read from outside goes on with its answer, and its run's own words alone do not",
       ctx do
    marks = fn read? ->
      run = ctx |> start!() |> asks()
      item = List.last(items(ctx))

      if read?,
        do: Ash.bulk_update!([item], :heard_outside, %{}, tenant: ctx.site.id, authorize?: false)

      answers(ctx, "Fourteen days.")
      drain()
      reload(ctx, run).data["steps"]["ask"]["touched"]
    end

    assert marks.(false) == nil
    assert [%{"door" => "team.give"}] = marks.(true)
  end
end
