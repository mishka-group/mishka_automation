# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.ExtraGroupRules do
  @moduledoc false
  alias MishkaAutomation.PluginsTest.{Majority, Race, Tolerate}

  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [Race, Majority, Tolerate]}}
end

defmodule MishkaAutomation.Test.Hooks.ReplaceJoinRules do
  @moduledoc false
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.PluginsTest.StrictAll

  def call(%{modules: modules} = data) do
    new_modules =
      modules
      |> Enum.map(&if(Plugins.key(&1) == "all", do: StrictAll, else: &1))
      |> Enum.reject(&(Plugins.key(&1) == "count"))

    {:reply, %{data | modules: new_modules}}
  end
end

defmodule MishkaAutomation.PluginsTest do
  # `register!/2` rebuilds a global event.
  use ExUnit.Case, async: false

  import MishkaAutomation.Test.Case, only: [plug_in: 2, queries: 1]

  alias MishkaAutomation.PipeKind
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Workflow.{Draft, Parts}
  alias MishkaCmsCore.Test.Installer

  defmodule Race do
    use MishkaAutomation.GroupMode,
      key: "test.race",
      label: "Race",
      summary: "Every step at once; the first good answer wins."

    @impl true
    def compile(group, members, %{rules: rules}),
      do: Parts.together(group, members, Map.merge(rules, %{"join" => "count", "count" => 1}))
  end

  defmodule Majority do
    use MishkaAutomation.JoinRule,
      key: "test.majority",
      label: "More than half",
      summary: "Done once more than half succeeded."

    @impl true
    def met?(%{ok: ok, total: total}, _options), do: ok * 2 > total

    @impl true
    def unmet(_counts, _options), do: :failed
  end

  defmodule StrictAll do
    use MishkaAutomation.JoinRule,
      key: "all",
      label: "Every branch, none open",
      summary: "Waits for every branch and nothing still open."

    @impl true
    def met?(%{ok: ok, total: total, open: open}, _options), do: ok >= total and open == 0
  end

  defmodule Tolerate do
    use MishkaAutomation.FailureRule,
      key: "test.tolerate",
      label: "Tolerate one",
      summary: "One failure is handed on; two stop the group.",
      chain: :skip

    @impl true
    def on_failed(%{failed: failed}, _options) when failed > 1, do: :close
    def on_failed(_counts, _options), do: :open
  end

  @events [
    {:group_modes, "automation:group_modes", Race},
    {:join_rules, "automation:join_rules", Majority},
    {:failure_rules, "automation:failure_rules", Tolerate}
  ]

  defp draft(mode) do
    %{
      "meta" => %{"name" => "Plugins"},
      "triggers" => [%{"type" => "manual"}],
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
    assert Enum.map(Plugins.infos(:join_rules), & &1.key) == ~w(all count approvals script)
    assert Enum.map(Plugins.infos(:failure_rules), & &1.key) == ~w(fail continue)

    for kind <- [:group_modes, :join_rules, :failure_rules], info <- Plugins.infos(kind) do
      assert is_binary(info.label) and is_binary(info.summary)
    end
  end

  test "every core module of every kind is one, or it would be left out in silence" do
    for kind <- Plugins.kinds(),
        module <- Plugins.core(kind),
        do: assert(Plugins.kind?(kind, module), "#{inspect(module)} is no module of #{kind}")
  end

  describe "pipe kinds" do
    test "the core's eight come first, each answering its contract" do
      assert Enum.map(Plugins.infos(:pipe_kinds), & &1.key) ==
               ~w(always condition success failure loop script_loop meet split)

      for module <- Plugins.all(:pipe_kinds) do
        info = module.info()
        assert info.tone in ~w(plain ok no loop blue teal)
        assert is_binary(info.icon) and is_binary(info.label)
      end
    end

    test "a loop is offered only for a pipe that goes back, the rest only for one that does not" do
      back = %{back?: true, outcomes: ["approved", "rejected", "error"], failures: ["error"]}
      forward = %{back | back?: false}

      assert PipeKind.Loop.offered?(%{}, back)
      refute PipeKind.Loop.offered?(%{}, forward)

      for kind <- [PipeKind.Always, PipeKind.Condition, PipeKind.Success, PipeKind.Failure] do
        assert kind.offered?(%{}, forward)
        refute kind.offered?(%{}, back)
      end
    end

    test "a meet is offered only for a pipe across lines, writes nothing and is the only kind with meets?" do
      across = %{back?: false, meets?: true, outcomes: ["ok", "error"], failures: ["error"]}

      assert PipeKind.Meet.offered?(%{}, across)
      refute PipeKind.Meet.offered?(%{}, %{across | meets?: false})
      refute PipeKind.Meet.offered?(%{}, %{across | back?: true})
      assert PipeKind.Meet.apply(%{"on" => "ok"}, %{}, across) == {:ok, %{}}

      assert Enum.filter(Plugins.all(:pipe_kinds), &PipeKind.meets?/1) == [PipeKind.Meet]
    end

    test "the success path needs a good outcome to follow" do
      refute PipeKind.Success.offered?(%{}, %{outcomes: ["error"], failures: ["error"]})
      assert PipeKind.Failure.offered?(%{}, %{outcomes: ["error"], failures: ["error"]})
    end

    test "a pipe is always unless it says, and its kind is a key" do
      assert {:ok, %{kind: "always", tone: nil}} = Draft.Pipe.builder(%{from: "a", to: "b"})

      assert {:ok, %{kind: "my_ext.otherwise"}} =
               Draft.Pipe.builder(%{from: "a", to: "b", kind: "my_ext.otherwise"})

      assert {:error, _errors} = Draft.Pipe.builder(%{from: "a", to: "b", kind: "Not a key!"})
    end
  end

  test "the core's join and failure rules decide from counts alone, with no query" do
    counts = %{total: 5, needed: 2, ok: 2, failed: 1, open: 2}

    {_answers, queries} =
      queries(fn ->
        for _ <- 1..1000 do
          assert MishkaAutomation.JoinRule.All.met?(counts, %{}) == false
          assert MishkaAutomation.JoinRule.Count.met?(counts, %{}) == true
          assert MishkaAutomation.FailureRule.Fail.on_failed(counts, %{}) == :close
          assert MishkaAutomation.FailureRule.Continue.on_failed(counts, %{}) == :open
        end
      end)

    assert queries == []
  end

  test "a plugin replaces a core module by its key and drops another" do
    :ok = plug_in(:join_rules, MishkaAutomation.Test.Hooks.ReplaceJoinRules)

    assert {:ok, StrictAll} = Plugins.fetch(:join_rules, "all")
    assert :error = Plugins.fetch(:join_rules, "count")
    assert Enum.map(Plugins.infos(:join_rules), & &1.key) == ["all", "approvals", "script"]
  end

  test "an extension's modes and rules come through their events, after the core's" do
    for {kind, event, module} <- @events do
      :ok = Installer.register!(MishkaAutomation.Test.Hooks.ExtraGroupRules, event)
      assert {:ok, ^module} = Plugins.fetch(kind, Plugins.key(module))
      assert List.last(Plugins.infos(kind)).key == Plugins.key(module)
    end

    assert {:ok, MishkaAutomation.GroupMode.Together} = Plugins.fetch(:group_modes, "together")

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
