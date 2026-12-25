# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.WatchTelemetryTest do
  @moduledoc """
  Whom an async test's `watch_telemetry/1` hears: itself, what it started, a process of the node
  and what one it killed started, never another test, running or ended, or what that one started.
  A handler of its own would hear them all, so no async test attaches one.
  """
  use ExUnit.Case, async: true

  import MishkaAutomation.Test.Case, only: [setup_sandbox: 1, watch_telemetry: 1]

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

  # The process of a test that went through the setup and ended.
  defp ended_test! do
    {pid, ref} =
      spawn_monitor(fn ->
        ExUnit.OnExitHandler.register(self())
        setup_sandbox(%{async: true})
      end)

    assert_receive {:DOWN, ^ref, :process, ^pid, :normal}
    ExUnit.OnExitHandler.run(pid, 5_000)
    pid
  end

  defp assert_heard(ref, from),
    do: assert_received({@event, ^ref, %{count: 1}, %{from: ^from}})

  test "it hears itself, its tasks and a server of the node" do
    ref = watch_telemetry([@event])

    emit(:itself)
    Task.await(Task.async(fn -> emit(:its_task) end))
    apart(:a_server)

    for from <- [:itself, :its_task, :a_server], do: assert_heard(ref, from)
  end

  test "it hears what a task it killed started, and what a server that stopped did" do
    ref = watch_telemetry([@event])

    killed = Task.async(fn -> Process.sleep(:infinity) end)
    Task.shutdown(killed, :brutal_kill)
    apart(:after_its_killed_task, [killed.pid, self()])
    apart(:after_a_killed_process, [killed.pid])
    stopped = apart(:a_server)
    apart(:after_a_stopped_server, [stopped])

    for from <- [:after_its_killed_task, :after_a_killed_process, :after_a_stopped_server],
        do: assert_heard(ref, from)
  end

  test "it does not hear another test, its tasks or what it left when it ended" do
    [other, ended] = [another_test!(), ended_test!()]
    ref = watch_telemetry([@event])

    Agent.get(other, fn _state -> emit(:another_test) end)
    apart(:its_task, [other])
    apart(:a_task_of_its_task, [self(), other])
    apart(:left_by_an_ended_test, [ended])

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
