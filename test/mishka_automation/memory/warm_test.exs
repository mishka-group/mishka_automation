# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.WarmTest do
  @moduledoc """
  The warm-up of memory plans as a node starts (#142): it waits for the host's repo instead of
  crashing when the app starts before it (or a mix task starts it with none), warms once the repo
  runs, and gives up quietly, logging no error, when it never comes.
  """
  # The warm-up task reads through the sandbox of its caller.
  use MishkaAutomation.Test.Case, async: false

  import ExUnit.CaptureLog

  alias MishkaAutomation.Memory.Warm

  @waiting [:mishka_cms, :automation_memory, :warm, :waiting]
  @stop [:mishka_cms, :automation_memory, :warm, :stop]

  test "it waits for the repo, then warms the plans" do
    ref = watch_telemetry([@waiting, @stop])
    repo = :automation_warm_test_repo

    {:ok, _task} = Warm.start_link(repo: repo, every_ms: 5, tries: 10_000)
    assert_receive {@waiting, ^ref, _left, %{repo: ^repo}}

    Process.register(self(), repo)
    assert_receive {@stop, ^ref, %{count: _plans}, %{result: :warmed}}
  end

  test "with no repo at all it gives up quietly, logging no error" do
    ref = watch_telemetry([@stop])

    log =
      capture_log(fn ->
        assert Warm.run(repo: :automation_no_repo, every_ms: 1, tries: 3) == :no_repo
      end)

    assert_receive {@stop, ^ref, %{count: 0}, %{result: :no_repo}}
    refute log =~ "[error]"
  end
end
