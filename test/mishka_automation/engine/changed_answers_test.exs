# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.ChangedAnswersTest do
  @moduledoc """
  A spell in which a service answers another way than its good answers (#345, ADR 0070): one card asks for
  all the runs that need the answer, they wait meanwhile, and they go on with a person's yes, with an
  answer that is as before, or with a new version.
  """
  # The net's stub is the node's.
  use MishkaAutomation.Test.Case, async: false

  import Req.Test, only: [set_req_test_to_shared: 1]

  require Ash.Query

  alias MishkaAutomation.{AnswerChange, Run, Tools, Wait}
  alias MishkaAutomation.Connection.Skips
  alias MishkaAutomation.Evals.AnswerShape
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.OutsideServer
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Install.Extensions

  @url "http://93.184.215.14/prices"
  @good %{"items" => [%{"name" => "Blue mug", "price" => 12}]}
  @renamed %{"items" => [%{"name" => "Blue mug", "amount" => 12}]}
  @emptied %{"items" => []}

  setup [:automation_site, :set_req_test_to_shared]

  defp reads({:tool, name}) do
    said = %{"answer" => %{"data" => @good}}
    {"cms.tool_call", %{"tool" => name, "args" => %{}}, said}
  end

  defp reads(settings), do: {"http", Map.put(settings, "url", @url), @good}

  defp service(answer) do
    test = self()

    stub_net(fn conn ->
      send(test, :asked)
      Req.Test.json(conn, answer)
    end)
  end

  defp draft(ctx, settings) do
    {type, settings, good} = reads(settings)

    check = %{
      "check" => "rule.answer_shape",
      "options" => %{"shape" => AnswerShape.remember(nil, good, ~D[2026-12-24])},
      "when_fails" => "hold"
    }

    step = &%{"id" => &1, "group" => "main", "type" => &2, "name" => &3, "settings" => &4}

    list = step.("list", type, "Price list", settings)

    %{
      project_id: ctx.project.id,
      draft: %{
        "meta" => %{"name" => "Prices"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "main", "name" => "Prices"}],
        "steps" => [
          Map.put(list, "checks", [check]),
          step.("write", "flow.log", "Write the prices", %{"message" => "Prices are in."})
        ],
        "pipes" => []
      }
    }
  end

  # A server with one tool that reads, which runs alone.
  defp outside!(ctx, answer) do
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")

    outside =
      OutsideServer.start!(
        tools: [OutsideServer.tool("prices", read: true)],
        answer: fn _tool, _args, _headers -> {:ok, answer} end
      )

    MishkaAutomation.HubServer
    |> Ash.Changeset.for_create(
      :add,
      %{name: "Shop", url: outside.url, auth: "none", prefix: "shop"},
      opts(ctx)
    )
    |> Ash.create!()

    drain()
    :ok = OutsideServer.confirm!("outside:shop:prices", ctx.admin, ctx.site.id)
    tool = Tools.of("outside:shop:prices", ctx.site.id)
    {:ok, _policy} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, tool, :alone)
    outside
  end

  defp person(:site_admin, ctx), do: ctx.admin

  # A master's account has no site.
  defp person(:master, ctx),
    do: ["*"] |> create_user_with_permissions!() |> AdminSite.acting(ctx.site.id)

  # At level 4 a step that changes something runs with no card of its own.
  defp workflow!(ctx, settings \\ %{}),
    do: ctx |> draft(settings) |> published_workflow!(opts(ctx)) |> at_level!(4)

  defp start!(ctx, workflow) do
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()
    run
  end

  defp state(ctx, %{id: id}) do
    %{state: state, held_for: held_for} = Ash.get!(Run, id, opts(ctx))
    {state, held_for}
  end

  defp cards(ctx) do
    Wait
    |> Ash.Query.filter(kind == :decision and state == :open)
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read!(opts(ctx))
  end

  defp answer!(ctx, card, answer) do
    note = if answer == "rejected", do: %{"note" => "Not this list."}, else: %{}
    MishkaAutomation.answer_wait!(card, Map.put(note, "answer", answer), opts(ctx))
    drain()
  end

  defp spell(ctx), do: Ash.read_one!(AnswerChange, authorize?: false, tenant: ctx.site.id)

  # The 15 minutes since the service was last asked are over.
  defp try_again(ctx) do
    row = spell(ctx)
    long_ago = DateTime.add(row.tried_at, -Skips.try_every_minutes(), :minute)
    Ash.Seed.update!(row, %{tried_at: long_ago})
    assert %{failure: 0} = AshOban.Test.schedule_and_run_triggers({AnswerChange, :try_again})
    drain()
  end

  # The pass every five minutes.
  defp let_go do
    MishkaAutomation.WaitReason.changed()
    drain()
  end

  defp asked_times(count \\ 0) do
    receive do
      :asked -> asked_times(count + 1)
    after
      0 -> count
    end
  end

  test "one card asks for all, the others wait without a call, and a yes lets that change through for them",
       ctx do
    service(@renamed)
    workflow = workflow!(ctx)
    [first, second, third] = for _start <- 1..3, do: start!(ctx, workflow)

    assert [card] = cards(ctx)
    assert card.run_id == first.id
    assert unmarked(card.decision["body"]) =~ "items[].price: it is missing"
    assert unmarked(card.decision["body"]) =~ "Any other change asks again"
    assert state(ctx, second) == {:held, :needs}
    assert asked_times() == 1

    answer!(ctx, card, "approved")
    for run <- [first, second, third], do: assert(state(ctx, run) == {:succeeded, nil})
    assert cards(ctx) == []

    later = start!(ctx, workflow)
    assert [%{run_id: run_id}] = cards(ctx)
    assert run_id == later.id, "a yes is for the runs that waited, not for every later one"
  end

  test "another change than the one the card showed opens a card of its own", ctx do
    service(@renamed)
    workflow = workflow!(ctx)
    [_first, second] = for _start <- 1..2, do: start!(ctx, workflow)
    [card] = cards(ctx)

    service(@emptied)
    answer!(ctx, card, "approved")

    assert [%{run_id: run_id, decision: %{"body" => body}}] = cards(ctx)
    assert run_id == second.id
    assert unmarked(body) =~ "items: it is empty"
  end

  test "a read is asked again every 15 minutes, and an answer as before lets what waits go on",
       ctx do
    service(@renamed)
    workflow = workflow!(ctx)
    [first, second] = for _start <- 1..2, do: start!(ctx, workflow)
    assert asked_times() == 1

    AshOban.Test.schedule_and_run_triggers({AnswerChange, :try_again})
    assert asked_times() == 0, "it was asked a moment ago"

    try_again(ctx)
    assert asked_times() == 1
    assert state(ctx, second) == {:held, :needs}

    stub_net(&Plug.Conn.send_resp(&1, 503, "down"))
    try_again(ctx)
    assert spell(ctx).open, "no answer says nothing about its shape"

    service(@good)
    try_again(ctx)
    refute spell(ctx).open
    assert state(ctx, second) == {:succeeded, nil}
    assert [%{run_id: run_id}] = cards(ctx)
    assert run_id == first.id, "its own answer is still the changed one"
  end

  for who <- [:site_admin, :master] do
    test "a tool of an outside server is asked again as the run's person: #{who}", ctx do
      outside = outside!(ctx, @good)
      ctx = %{ctx | admin: person(unquote(who), ctx)}
      workflow = workflow!(ctx, {:tool, "outside:shop:prices"})

      :ok = OutsideServer.set!(outside, :answer, fn _, _, _ -> {:ok, @renamed} end)
      [_first, second] = for _start <- 1..2, do: start!(ctx, workflow)
      assert %{open: true, reads: true} = spell(ctx)
      assert state(ctx, second) == {:held, :needs}

      :ok = OutsideServer.set!(outside, :answer, fn _, _, _ -> {:ok, @good} end)
      try_again(ctx)
      refute spell(ctx).open
      assert state(ctx, second) == {:succeeded, nil}
    end
  end

  test "a no to a read asks nobody again; a run that was stopped with its card is asked anew",
       ctx do
    service(@renamed)
    workflow = workflow!(ctx)
    [first, second] = for _start <- 1..2, do: start!(ctx, workflow)
    MishkaAutomation.cancel_run!(first, %{}, opts(ctx))
    let_go()
    assert [%{run_id: run_id} = card] = cards(ctx)
    assert run_id == second.id

    third = start!(ctx, workflow)
    answer!(ctx, card, "rejected")
    assert state(ctx, second) == {:cancelled, nil}
    let_go()
    assert state(ctx, third) == {:held, :needs}
    assert cards(ctx) == []

    service(@good)
    try_again(ctx)
    assert state(ctx, third) == {:succeeded, nil}
  end

  test "a call that changes something is never made by itself; a no ends its run and the next one asks",
       ctx do
    service(@renamed)
    workflow = workflow!(ctx, %{"method" => "POST"})
    [first, second] = for _start <- 1..2, do: start!(ctx, workflow)
    assert asked_times() == 1

    refute spell(ctx).reads
    try_again(ctx)
    assert asked_times() == 0

    [card] = cards(ctx)
    answer!(ctx, card, "rejected")
    assert state(ctx, first) == {:cancelled, nil}
    assert [%{run_id: run_id}] = cards(ctx)
    assert run_id == second.id
  end

  test "no other workflow waits, and a new version lets go what waited", ctx do
    service(@renamed)
    workflow = workflow!(ctx)
    [_first, second] = for _start <- 1..2, do: start!(ctx, workflow)

    other = start!(ctx, workflow!(ctx))
    assert state(ctx, other) == {:waiting, nil}
    assert length(cards(ctx)) == 2

    service(@good)
    {:ok, _live} = MishkaAutomation.publish_workflow(workflow, %{}, opts(ctx))
    drain()
    assert state(ctx, second) == {:succeeded, nil}
  end

  test "an archive ends the runs that wait for it", ctx do
    service(@renamed)
    workflow = workflow!(ctx)
    for _start <- 1..2, do: start!(ctx, workflow)
    MishkaAutomation.archive_workflow!(workflow, %{}, opts(ctx))
    MishkaAutomation.Test.Later.minute_later(workflow)

    assert Run |> Ash.read!(opts(ctx)) |> Enum.all?(&(&1.state == :cancelled))
    assert cards(ctx) == []
  end
end
