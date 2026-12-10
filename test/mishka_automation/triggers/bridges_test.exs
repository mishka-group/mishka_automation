# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.BridgesTest do
  @moduledoc """
  A listed telemetry event or PubSub message starts the workflows that listen on its signal, in
  its own site, with plain data as the run's input; an event with no site starts nothing, and
  Automation's own events are refused.
  """

  # The bridges are one named process and telemetry handlers are global; the sandbox is shared
  # with the task that sends the signal.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Triggers.Bridges

  @sent [:mishka_cms, :automation_bridge, :sent]
  @no_site [:mishka_cms, :automation_bridge, :no_site]

  setup do
    ctx = live_workflow()

    {:ok, _trigger} =
      MishkaAutomation.add_trigger(
        %{workflow_id: ctx.workflow.id, type: "signal", settings: %{"name" => "shop.order_paid"}},
        actor: ctx.admin,
        tenant: ctx.site.id
      )

    on_exit(fn -> Bridges.detach("shop.order_paid") end)
    ctx
  end

  defp runs(ctx), do: MishkaAutomation.list_runs!(actor: ctx.admin, tenant: ctx.site.id)

  test "a telemetry event starts the workflow, with its metadata and measurements as input",
       ctx do
    ref = watch_telemetry([@sent])

    {:ok, _bridge} =
      Bridges.attach(name: "shop.order_paid", telemetry: [:shop_test, :order, :paid])

    :telemetry.execute([:shop_test, :order, :paid], %{amount: 42}, %{
      site_id: ctx.site.id,
      order: "A-1",
      at: ~U[2026-12-09 10:00:00Z],
      caller: self()
    })

    site_id = ctx.site.id
    assert_receive {@sent, ^ref, %{triggers: 1}, %{site_id: ^site_id, source: :telemetry}}
    Oban.drain_queue(queue: :automation)

    assert [%{started_by_kind: :signal, input: input}] = runs(ctx)
    assert %{"amount" => 42, "order" => "A-1", "at" => "2026-12-09T10:00:00Z"} = input
    refute Map.has_key?(input, "caller")
  end

  test "a PubSub message starts the workflow; the site is read from the key it names", ctx do
    ref = watch_telemetry([@sent])

    {:ok, _bridge} =
      Bridges.attach(name: "shop.order_paid", pubsub: "shop_test:orders", site_key: :store)

    Phoenix.PubSub.broadcast(
      MishkaCmsCore.PubSub,
      "shop_test:orders",
      {:paid, %{store: ctx.site.id, order: "B-2"}}
    )

    assert_receive {@sent, ^ref, %{triggers: 1}, %{source: :pubsub}}
    Oban.drain_queue(queue: :automation)
    assert [%{input: %{"order" => "B-2"}}] = runs(ctx)
  end

  test "an event with no site starts nothing and says so", ctx do
    ref = watch_telemetry([@no_site, @sent])

    {:ok, _bridge} =
      Bridges.attach(name: "shop.order_paid", telemetry: [:shop_test, :order, :paid])

    :telemetry.execute([:shop_test, :order, :paid], %{amount: 1}, %{order: "C-3"})

    assert_receive {@no_site, ^ref, _measurements, %{name: "shop.order_paid", source: :telemetry}}
    refute_received {@sent, ^ref, _measurements, _metadata}
    assert runs(ctx) == []
  end

  test "a bridge is taken off and hears nothing more", ctx do
    ref = watch_telemetry([@no_site])

    {:ok, _bridge} =
      Bridges.attach(name: "shop.order_paid", telemetry: [:shop_test, :order, :paid])

    :ok = Bridges.detach("shop.order_paid")

    :telemetry.execute([:shop_test, :order, :paid], %{}, %{})
    refute_received {@no_site, ^ref, _measurements, _metadata}
    assert runs(ctx) == []
  end

  test "a bridge needs one source, and never Automation's own events" do
    for attrs <- [
          %{name: "x.y"},
          %{name: "x.y", telemetry: [:a], pubsub: "b"},
          %{name: "x.y", telemetry: [:mishka_cms, :automation_run, :stop]},
          %{name: "x.y", pubsub: "automation:runs"},
          %{name: "x.y", telemetry: ["a"]},
          %{name: "Not a name", pubsub: "b"}
        ],
        do: assert({:error, _errors} = Bridges.attach(attrs))
  end

  test "plain data only: records' public fields, no process ids, references or functions" do
    assert Bridges.payload(%{a: self(), b: make_ref(), c: & &1, d: [1, :two, {3}], e: %{f: :g}}) ==
             %{"d" => [1, "two"], "e" => %{"f" => "g"}}
  end
end
