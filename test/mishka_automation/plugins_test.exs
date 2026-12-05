# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Plugins.ExtraGroupRules do
  @moduledoc false
  alias MishkaAutomation.PluginsTest.{Majority, Race, Tolerate}

  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [Race, Majority, Tolerate]}}
end

defmodule MishkaAutomation.PluginsTest do
  # `register!/2` rebuilds a global event.
  use ExUnit.Case, async: false

  alias MishkaAutomation.PipeKinds
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Workflow.{Draft, Parts}
  alias MishkaCmsCore.Test.Installer

  defmodule Race do
    @behaviour MishkaAutomation.GroupMode
    def key, do: "test.race"
    def label, do: "Race"
    def summary, do: "Every step at once; the first good answer wins."
    def settings, do: nil

    def compile(group, members, %{rules: rules}),
      do: Parts.together(group, members, Map.merge(rules, %{"join" => "count", "count" => 1}))
  end

  defmodule Majority do
    @behaviour MishkaAutomation.JoinRule
    def key, do: "test.majority"
    def label, do: "More than half"
    def summary, do: "Done once more than half succeeded."
    def settings, do: nil
    def met?(%{ok: ok, total: total}, _options), do: ok * 2 > total
    def unmet(_counts, _options), do: :failed
  end

  defmodule Tolerate do
    @behaviour MishkaAutomation.FailureRule
    def key, do: "test.tolerate"
    def label, do: "Tolerate one"
    def summary, do: "One failure is handed on; two stop the group."
    def settings, do: nil
    def on_failed(%{failed: failed}, _options) when failed > 1, do: :close
    def on_failed(_counts, _options), do: :open
    def chain, do: :skip
  end

  @events [
    {:group_modes, "automation:group_modes", Race},
    {:join_rules, "automation:join_rules", Majority},
    {:failure_rules, "automation:failure_rules", Tolerate}
  ]

  defp draft(mode) do
    %{
      "meta" => %{"name" => "Plugins"},
      "trigger" => %{"type" => "manual"},
      "groups" => [%{"key" => "share", "name" => "Share", "mode" => mode}],
      "steps" =>
        for id <- ["a", "b"] do
          %{
            "id" => id,
            "group" => "share",
            "type" => "delay",
            "name" => id,
            "settings" => %{"seconds" => 1}
          }
        end
    }
  end

  test "the core's modules are there with no plugin, each answering its contract" do
    assert Enum.map(Plugins.infos(:group_modes), & &1.key) == ~w(in_order together for_each)
    assert Enum.map(Plugins.infos(:join_rules), & &1.key) == ~w(all count)
    assert Enum.map(Plugins.infos(:failure_rules), & &1.key) == ~w(fail continue)

    for kind <- [:group_modes, :join_rules, :failure_rules], info <- Plugins.infos(kind) do
      assert is_binary(info.label) and is_binary(info.summary)
    end
  end

  describe "pipe kinds" do
    test "the core's five come first, each answering its contract" do
      assert Enum.map(Plugins.infos(:pipe_kinds), & &1.key) ==
               ~w(always condition success failure loop)

      for module <- Plugins.all(:pipe_kinds) do
        assert module.tone() in ~w(plain ok no loop)
        assert is_binary(module.icon()) and is_binary(module.label())
      end
    end

    test "a loop is offered only for a pipe that goes back, the rest only for one that does not" do
      back = %{back?: true, outcomes: ["approved", "rejected", "error"], failures: ["error"]}
      forward = %{back | back?: false}

      assert PipeKinds.Loop.offered?(%{}, back)
      refute PipeKinds.Loop.offered?(%{}, forward)

      for kind <- [PipeKinds.Always, PipeKinds.Condition, PipeKinds.Success, PipeKinds.Failure] do
        assert kind.offered?(%{}, forward)
        refute kind.offered?(%{}, back)
      end
    end

    test "the success path needs a good outcome to follow" do
      refute PipeKinds.Success.offered?(%{}, %{outcomes: ["error"], failures: ["error"]})
      assert PipeKinds.Failure.offered?(%{}, %{outcomes: ["error"], failures: ["error"]})
    end

    test "a pipe is always unless it says, and its kind is a key" do
      assert {:ok, %{kind: "always", tone: "plain"}} = Draft.Pipe.builder(%{from: "a", to: "b"})

      assert {:ok, %{kind: "my_ext.otherwise"}} =
               Draft.Pipe.builder(%{from: "a", to: "b", kind: "my_ext.otherwise"})

      assert {:error, _errors} = Draft.Pipe.builder(%{from: "a", to: "b", kind: "Not a key!"})
    end
  end

  test "the core's join and failure rules decide from counts alone, with no query" do
    ref = :telemetry_test.attach_event_handlers(self(), [[:mishka_automation, :repo, :query]])
    counts = %{total: 5, needed: 2, ok: 2, failed: 1, open: 2}

    for _ <- 1..1000 do
      assert MishkaAutomation.JoinRules.All.met?(counts, %{}) == false
      assert MishkaAutomation.JoinRules.Count.met?(counts, %{}) == true
      assert MishkaAutomation.FailureRules.Fail.on_failed(counts, %{}) == :close
      assert MishkaAutomation.FailureRules.Continue.on_failed(counts, %{}) == :open
    end

    refute_received {[:mishka_automation, :repo, :query], ^ref, _, _}
  end

  test "an extension's modes and rules come through their events, after the core's, never replacing one" do
    for {kind, event, module} <- @events do
      :ok = Installer.register!(MishkaAutomation.Test.Plugins.ExtraGroupRules, event)
      assert {:ok, ^module} = Plugins.fetch(kind, module.key())
      assert List.last(Plugins.infos(kind)).key == module.key()
    end

    assert {:ok, MishkaAutomation.GroupModes.Together} = Plugins.fetch(:group_modes, "together")

    assert {:ok, attrs} = Draft.compile(draft("test.race"))
    assert Enum.map(attrs["steps"], & &1["id"]) == ["share__together", "a", "b", "share__join"]

    assert %{"join" => "count", "count" => 1, "on_failure" => "fail"} =
             hd(Enum.reverse(attrs["steps"]))["settings"]
  end

  test "a draft whose group mode no plugin adds is refused on that group" do
    assert {:error, [error]} = Draft.compile(draft("test.race"))
    assert error.group == "share"
    assert error.message =~ "test.race"
  end
end
