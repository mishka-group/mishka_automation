# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.CallCapTest do
  @moduledoc """
  How many model calls one server makes at once is the limit of its call lane's queue: the one a master
  keeps, and the one its Oban was started with while none is kept.
  """
  # The settings' memory is every test's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Engine.CallCap
  alias MishkaCmsCore.Settings

  @oban MishkaAutomation.Engine.CallCapTest.Oban

  setup do
    on_exit(fn -> Settings.put(CallCap.key(), nil) end)
  end

  defp oban!(queues) do
    start_supervised!(
      {Oban,
       name: @oban,
       repo: MishkaAutomation.Repo,
       testing: :disabled,
       notifier: Oban.Notifiers.Isolated,
       peer: Oban.Peers.Isolated,
       plugins: [],
       queues: queues}
    )
  end

  defp limit(queue), do: Oban.check_queue(@oban, queue: queue).limit

  test "the kept limit is put on the server's queue, and the first one comes back without it" do
    oban!(automation_calls: 3, automation_runs: 4)
    assert CallCap.refresh(@oban) == :ok
    assert limit(:automation_calls) == 3

    Settings.put(CallCap.key(), 120)
    assert CallCap.refresh(@oban) == :ok
    assert limit(:automation_calls) == 120
    assert limit(:automation_runs) == 4

    Settings.put(CallCap.key(), nil)
    assert CallCap.refresh(@oban) == :ok
    assert limit(:automation_calls) == 3
  end

  test "a limit above the ceiling is the ceiling" do
    oban!(automation_calls: 3)
    Settings.put(CallCap.key(), CallCap.ceiling() + 1)
    assert CallCap.refresh(@oban) == :ok
    assert limit(:automation_calls) == CallCap.ceiling()
  end

  test "a server with no such queue, or whose Oban is not there, is left alone" do
    assert CallCap.refresh(@oban) == :none
    oban!(automation_runs: 4)
    assert CallCap.refresh(@oban) == :none
    assert limit(:automation_runs) == 4
  end
end
