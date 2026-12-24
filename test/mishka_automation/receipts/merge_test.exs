# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Receipts.MergeTest do
  @moduledoc "How two copies of one receipt are put together (#85): a stage only moves forward."
  use ExUnit.Case, async: true

  alias MishkaAutomation.Receipts.Merge

  @early "2026-12-20T10:00:00.000000Z"
  @late "2026-12-20T10:00:09.000000Z"
  @feed "MyShop.Workers.Feed"

  defp stage(name, status, opts \\ []) do
    %{
      "kind" => opts[:kind] || name,
      "name" => name,
      "key" => opts[:key],
      "layer" => "app",
      "status" => status,
      "at" => opts[:at] || @early,
      "limits" => "What it does not prove"
    }
  end

  defp receipt(stages) do
    %{
      status: "partial",
      required: ["action_committed", "feed"],
      stages: stages,
      evidence_at: @early
    }
  end

  defp waiting,
    do:
      receipt([
        stage("action_committed", "verified"),
        stage("feed", "unverified", kind: "job_done", key: @feed)
      ])

  defp done(status, key \\ @feed) do
    "job_done"
    |> stage(status, key: key, at: @late)
    |> Map.merge(%{"layer" => "db", "limits" => nil})
  end

  describe "report/3" do
    test "a waiting stage takes the answer, keeps its own name and names the node" do
      assert %{stages: [_committed, feed], status: "verified", evidence_at: at} =
               Merge.report(waiting(), done("verified"), "two@host")

      assert %{"name" => "feed", "status" => "verified", "node" => "two@host"} = feed
      assert {feed["layer"], feed["limits"]} == {"app", "What it does not prove"}
      assert DateTime.to_iso8601(at) == @late
    end

    test "a job of another worker changes nothing" do
      assert Merge.report(waiting(), done("verified", "MyShop.Workers.Other"), "two@host") ==
               :unchanged
    end

    test "a failed stage stays failed, and the receipt with it" do
      failed = Merge.report(waiting(), done("failed"), "two@host")
      assert failed.status == "failed"
      assert Merge.report(failed, done("verified"), "three@host") == :unchanged
    end
  end

  describe "copy/2" do
    test "an answer another node gave is kept when a newer copy still waits for it" do
      saved = Merge.report(waiting(), done("verified"), "two@host")
      copy = receipt([stage("action_committed", "verified"), stage("feed", "unverified")])

      assert %{status: "verified", stages: [_committed, %{"node" => "two@host"}]} =
               Merge.copy(saved, copy)
    end

    test "an older copy takes nothing back" do
      saved = %{waiting() | stages: [stage("action_committed", "verified"), done("verified")]}
      older = receipt([stage("action_committed", "unverified"), stage("job_done", "unverified")])
      merged = Merge.copy(%{saved | required: ["action_committed"]}, older)
      assert Enum.map(merged.stages, & &1["status"]) == ["verified", "verified"]
    end

    test "of two answers of its own node the later one holds: a job tried again passed" do
      failed = receipt([stage("feed", "failed")])
      passed = receipt([stage("feed", "verified", at: @late)])
      assert %{stages: [%{"status" => "verified"}]} = Merge.copy(failed, passed)
      assert %{stages: [%{"status" => "verified"}]} = Merge.copy(passed, failed)
    end
  end
end
