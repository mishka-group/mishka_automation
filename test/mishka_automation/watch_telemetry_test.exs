# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.WatchTelemetryTest do
  @moduledoc """
  Whom an async test's `watch_telemetry/1` hears: itself, what it started, a process of the node
  and what one that has ended started, never another running test or what that one started. A handler of its own would hear them all, so
  no async test attaches one.
  """
  use ExUnit.Case, async: true

  import MishkaAutomation.Test.Case, only: [watch_telemetry: 1]

  @event [:mishka_automation, :watch_telemetry_test]

  defp emit(from), do: :telemetry.execute(@event, %{count: 1}, %{from: from})

  # Emits in a process that is no task of this test, as a server or another test is.
  defp apart(from, callers \\ []) do
    {pid, ref} =
      spawn_monitor(fn ->
        Process.put(:"$callers", callers)
        emit(from)
      end)

    assert_receive {:DOWN, ^ref, :process, ^pid, :normal}
    pid
  end

  # The process of a test that runs beside this one, as ExUnit keeps it.
  defp another_test! do
    pid = start_supervised!({Agent, fn -> nil end})
    :ok = ExUnit.OnExitHandler.register(pid)
    on_exit(fn -> ExUnit.OnExitHandler.run(pid, 100) end)
    pid
  end

  test "it hears itself, its tasks and a server, not another test and what that started" do
    other = another_test!()
    ref = watch_telemetry([@event])

    emit(:itself)
    Task.await(Task.async(fn -> emit(:its_task) end))
    gone = apart(:a_server)

    Agent.get(other, fn _state -> emit(:another_test) end)
    apart(:its_page, [other])
    apart(:its_page_too, [self(), other])
    apart(:started_by_one_that_ended, [gone])

    for from <- [:itself, :its_task, :a_server, :started_by_one_that_ended],
        do: assert_received({@event, ^ref, %{count: 1}, %{from: ^from}})

    refute_received {@event, ^ref, _measurements, _metadata}
  end

  # It reads the tests' own source, as the border tests read the code's.
  # credo:disable-for-next-line Jump.CredoChecks.VacuousTest
  test "no file of async tests attaches a handler itself" do
    found =
      for file <- Path.wildcard("test/**/*_test.exs"),
          file != Path.relative_to_cwd(__ENV__.file),
          source = File.read!(file),
          source =~ ~r/^  use .*async: true/m or source =~ ~r/^    async: true/m,
          source =~ ~r/:telemetry(_test)?\.attach/,
          do: file

    assert found == [], "use watch_telemetry/1 in:\n" <> Enum.join(found, "\n")
  end
end
