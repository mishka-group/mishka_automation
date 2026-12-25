# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.BeforeTapTest do
  @moduledoc """
  A tap on an event that is asked before something happens harms nobody (#146): while one site
  starts and stops listening, and while the taps' own process is killed and comes back, another
  site's save is never refused, though the event refuses every save while one of its plugins cannot
  run or raises (`MishkaAutomation.Test.ProbeShop.before_save/2`, as the core asks before an
  account is saved). A site that does not listen pays a lookup in memory, and no query.
  """

  # The taps and the compiled events are every test's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Test.ProbeShop
  alias MishkaAutomation.Triggers.Taps

  @event "probe_shop:order:before_save"
  @order %{"number" => 7}

  setup do
    MishkaInstaller.Event.Discovery.refresh()
    ref = watch_telemetry([Taps.synced_event() | Taps.tap_events()])
    listening = Ash.UUID.generate()
    saving = Ash.UUID.generate()

    on_exit(fn ->
      Taps.put(listening, %{})
      :sys.get_state(Taps)
    end)

    %{ref: ref, listening: listening, saving: saving}
  end

  defp listen(%{ref: ref, listening: site_id}) do
    Taps.put(site_id, %{@event => :background})
    assert_receive {[_, _, :synced], ^ref, %{events: 1}, %{site_id: ^site_id}}
    assert_received {[_, _, :tapped], ^ref, _none, %{event: @event, outcome: :ok}}
  end

  defp stop_listening(%{ref: ref, listening: site_id}) do
    Taps.put(site_id, %{})
    assert_receive {[_, _, :synced], ^ref, %{events: 0}, %{site_id: ^site_id}}
    assert_received {[_, _, :untapped], ^ref, _none, %{event: @event, outcome: :ok}}
  end

  # Processes that save the whole time `fun` runs; answers how often each result came back.
  defp while_saving(site_id, fun) do
    test = self()

    savers =
      for _n <- 1..4 do
        Task.async(fn ->
          result = ProbeShop.before_save(@order, site_id)
          send(test, {:saving, self()})
          save(site_id, %{result => 1})
        end)
      end

    for %{pid: pid} <- savers, do: assert_receive({:saving, ^pid})
    fun.()
    for %{pid: pid} <- savers, do: send(pid, :stop)

    savers
    |> Task.await_many()
    |> Enum.reduce(&Map.merge(&1, &2, fn _result, one, other -> one + other end))
  end

  defp save(site_id, results) do
    receive do
      :stop -> results
    after
      0 ->
        save(site_id, Map.update(results, ProbeShop.before_save(@order, site_id), 1, &(&1 + 1)))
    end
  end

  test "no save of another site is refused while a tap is added and removed", ctx do
    results =
      while_saving(ctx.saving, fn ->
        for _n <- 1..10 do
          listen(ctx)
          stop_listening(ctx)
        end
      end)

    assert Map.keys(results) == [@order]
  end

  test "no save of another site is refused while the taps' process is killed and comes back",
       ctx do
    listen(ctx)
    %{ref: ref, listening: listening} = ctx

    results =
      while_saving(ctx.saving, fn ->
        for _n <- 1..3 do
          pid = Process.whereis(Taps)
          down = Process.monitor(pid)
          Process.exit(pid, :kill)
          assert_receive {:DOWN, ^down, :process, ^pid, :killed}
          assert_receive {[_, _, :synced], ^ref, %{events: 1}, %{site_id: ^listening}}
        end
      end)

    assert Map.keys(results) == [@order]
    assert Taps.listening?(@event, listening), "the site still listens after the process is back"
    assert Taps.tapped?(@event)
  end

  test "a site that does not listen pays a lookup in memory and no query", ctx do
    {_saved, []} = queries(fn -> ProbeShop.before_save(@order, ctx.saving) end)
    before = cost(ctx.saving)
    listen(ctx)

    assert {@order, []} = queries(fn -> ProbeShop.before_save(@order, ctx.saving) end)
    assert cost(ctx.saving) - before < 1_000, "reductions of one call, over an event with no tap"
  end

  defp cost(site_id) do
    {:reductions, before} = Process.info(self(), :reductions)
    for _n <- 1..100, do: ProbeShop.before_save(@order, site_id)
    {:reductions, later} = Process.info(self(), :reductions)
    div(later - before, 100)
  end
end
