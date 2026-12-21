# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.InFlightTest do
  @moduledoc """
  The holds of calls in flight (#258): each call sees the calls held before it, a process holds
  one call at a time, and a hold ends with its release, its process or its longest wait: the
  next hold and every read let go of the ones that ended.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Spend.InFlight

  defp dollars(value), do: Decimal.new("#{value}")

  defp hold_in_task(ids, worst, until \\ 60_000) do
    test = self()

    task =
      Task.async(fn ->
        held = InFlight.reserve(ids, dollars(worst), until)
        send(test, {:held, self(), held})

        receive do
          :release -> InFlight.release()
          :exit -> :ok
        end
      end)

    assert_receive {:held, pid, held} when pid == task.pid
    {task, held}
  end

  test "each call sees what the calls before it hold, and its own second hold replaces its first" do
    id = Ecto.UUID.generate()
    {first, seen} = hold_in_task([id], "1.25")
    assert Decimal.equal?(seen[id], 0)

    {second, seen} = hold_in_task([id], "0.75")
    assert Decimal.equal?(seen[id], "1.25")

    assert Decimal.equal?(InFlight.reserve([id], dollars(1), 60_000)[id], 2)
    assert Decimal.equal?(InFlight.reserve([id], dollars(3), 60_000)[id], 2)
    assert Decimal.equal?(InFlight.others([id])[id], 2)

    send(first.pid, :release)
    Task.await(first)
    assert Decimal.equal?(InFlight.others([id])[id], "0.75")

    InFlight.release()
    send(second.pid, :release)
    Task.await(second)
    assert Decimal.equal?(InFlight.others([id])[id], 0)
  end

  test "a hold of a process that exited, or past its longest wait, counts for nothing" do
    id = Ecto.UUID.generate()
    {gone, _seen} = hold_in_task([id], 2)
    send(gone.pid, :exit)
    Task.await(gone)

    {late, seen} = hold_in_task([id], 3, 0)
    assert Decimal.equal?(seen[id], 0)
    ref = Process.monitor(late.pid)
    assert Decimal.equal?(InFlight.others([id])[id], 0)

    send(late.pid, :exit)
    assert_receive {:DOWN, ^ref, :process, _pid, _reason}

    {killed, _seen} = hold_in_task([id], 4)
    ref = Process.monitor(killed.pid)
    Process.unlink(killed.pid)
    Process.exit(killed.pid, :kill)
    assert_receive {:DOWN, ^ref, :process, _pid, :killed}
    assert Decimal.equal?(InFlight.others([id])[id], 0)
  end

  test "a worst case of zero holds nothing" do
    id = Ecto.UUID.generate()
    {zero, seen} = hold_in_task([id], 0)
    assert Decimal.equal?(seen[id], 0)
    assert Decimal.equal?(InFlight.others([id])[id], 0)
    send(zero.pid, :exit)
    Task.await(zero)
  end

  test "a moment is told once a period, and again in the next one" do
    moment = {:held, Ecto.UUID.generate()}
    assert InFlight.once?(moment, ~D[2026-11-01])
    refute InFlight.once?(moment, ~D[2026-11-01])
    assert InFlight.once?(moment, ~D[2026-12-01])
    refute InFlight.once?(moment, ~D[2026-12-01])
  end
end
