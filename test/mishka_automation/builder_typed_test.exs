# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.TypedTest do
  use ExUnit.Case, async: true
  alias MishkaAutomation.Plugins

  alias MishkaAutomation.Builder.Typed
  alias MishkaAutomationWeb.Builder.Guard

  describe "the forms saved as you type" do
    test "a step's setup is its settings, cast by its type's shape" do
      ops =
        Typed.ops(
          MishkaAutomation.Builder.StepSetup,
          "fetch",
          %{"settings" => %{"url" => "https://a.b", "nope" => "x"}},
          %{
            settings_module: MishkaAutomation.StepType.Http.Settings
          }
        )

      assert [%{"kind" => "set_data", "id" => "fetch", "path" => ["settings"], "value" => value}] =
               ops

      assert value["url"] == "https://a.b"
      refute Map.has_key?(value, "nope")
    end

    test "a step's guard is its timeout and its tries" do
      ops =
        Typed.ops(
          MishkaAutomation.Builder.StepGuard,
          "fetch",
          %{"timeout_seconds" => "30", "attempts" => "2"},
          %{}
        )

      assert Enum.map(ops, & &1["path"]) == [["timeout_seconds"], ["retry", "max_attempts"]]
      assert Enum.map(ops, & &1["value"]) == [30, 2]
    end

    test "a group's rules go under rules, its mode beside them, an emptied one is taken out" do
      ops =
        Typed.ops(
          MishkaAutomation.Builder.GroupSetup,
          "write",
          %{
            "mode" => "together",
            "on_failure" => "continue",
            "join" => "",
            "max_parallel" => "5",
            "retry_times" => "1",
            "retry_then" => "ask"
          },
          %{}
        )

      paths = Map.new(ops, &{&1["path"], &1["value"]})
      assert paths[["mode"]] == "together"
      assert paths[["rules", "on_failure"]] == "continue"
      assert paths[["rules", "max_parallel"]] == 5
      assert paths[["rules", "retry", "times"]] == 1
      assert paths[["rules", "retry", "then"]] == "ask"
      assert {:ok, nil} = Map.fetch(paths, ["rules", "join"])
      refute Map.has_key?(paths, ["rules", "count"])
    end

    test "a step's emptied time limit and tries are taken out, a word in them changes nothing" do
      paths = fn values ->
        MishkaAutomation.Builder.StepGuard
        |> Typed.ops("ask", values, %{})
        |> Map.new(&{&1["path"], &1["value"]})
      end

      assert paths.(%{"timeout_seconds" => "", "attempts" => ""}) ==
               %{["timeout_seconds"] => nil, ["retry", "max_attempts"] => nil}

      assert paths.(%{"timeout_seconds" => "60", "attempts" => "2"}) ==
               %{["timeout_seconds"] => 60, ["retry", "max_attempts"] => 2}

      assert paths.(%{"timeout_seconds" => "soon"}) == %{}
    end

    test "a script's code and limits are its settings, a number typed as text cast, an empty one left out" do
      ops =
        Typed.ops(
          MishkaAutomation.Builder.ScriptSetup,
          "calc",
          %{"code" => "return 1", "time_limit_ms" => "500", "memory_mb" => ""},
          %{settings: %{"code" => "return 0", "memory_mb" => 8}}
        )

      assert [%{"path" => ["settings"], "value" => value}] = ops
      assert value == %{"code" => "return 1", "time_limit_ms" => 500}

      assert Typed.setup_values(MishkaAutomation.Builder.ScriptSetup, value) == %{
               code: "return 1",
               time_limit_ms: 500,
               memory_mb: nil
             }
    end

    test "a group's Lua Done when goes under join_options, only with the script rule" do
      values = %{"mode" => "together", "join" => "script", "join_expression" => "ok >= 2"}
      ops = Typed.ops(MishkaAutomation.Builder.GroupSetup, "write", values, %{})
      paths = Map.new(ops, &{&1["path"], &1["value"]})
      assert paths[["rules", "join_options", "expression"]] == "ok >= 2"

      ops =
        Typed.ops(MishkaAutomation.Builder.GroupSetup, "write", %{values | "join" => "all"}, %{})

      refute Enum.any?(ops, &(&1["path"] == ["rules", "join_options", "expression"]))

      ops =
        Typed.ops(
          MishkaAutomation.Builder.GroupSetup,
          "write",
          %{values | "mode" => "in_order"},
          %{}
        )

      assert %{"value" => nil} = Enum.find(ops, &(&1["path"] == ["rules", "join_options"]))
    end
  end

  describe "the Guard box" do
    test "a decision card is always a person, an outside action asks at levels 1 and 2" do
      assert {:person, _} = Guard.at(4, %{kind: :human, effect: :none})
      assert {:asks, _} = Guard.at(2, %{kind: :tool, effect: :outside})
      assert {:alone, _} = Guard.at(3, %{kind: :tool, effect: :outside})
      assert {:asks, _} = Guard.at(2, %{kind: :tool, effect: :permanent})
      assert {:alone, _} = Guard.at(4, %{kind: :tool, effect: :permanent})
      assert {:asks, _} = Guard.at(4, %{kind: :tool, effect: :none, risk_class: "payments"})
      assert {:asks, _} = Guard.at(1, %{kind: :tool, effect: :none})
      assert {:alone, _} = Guard.at(1, %{kind: :auto, effect: :none})
    end
  end

  describe "the words of a step's Setup" do
    test "every field of a step type with settings has the type's own words, never its key" do
      for type <- ["http", "health_check", "delay", "for_each"] do
        {:ok, module} = MishkaAutomation.plugin(:step_types, type)

        keys =
          Typed.setup_keys(%{step_type: module, settings_module: Plugins.values(module).settings})

        assert keys != []

        for key <- keys do
          raw = key[:name] |> Atom.to_string() |> String.replace("_", " ") |> String.capitalize()
          assert key[:label] == module.labels()[key[:name]], "#{type}.#{key[:name]}"
          refute key[:label] == raw and raw =~ ~r/ (ms|from)$|^Url$/, "#{type}.#{key[:name]}"
        end
      end
    end

    test "an HTTP step reads Address, not Url" do
      {:ok, module} = MishkaAutomation.plugin(:step_types, "http")

      keys =
        Typed.setup_keys(%{step_type: module, settings_module: Plugins.values(module).settings})

      assert Enum.find(keys, &(&1[:name] == :url))[:label] == "Address"
    end
  end

  describe "a code box's language" do
    defp state(params, kept \\ %{}),
      do: %{form: Phoenix.Component.to_form(params, as: :form), field_values: kept}

    test "follows Written in as the form holds it, and is Lua while none is chosen" do
      assert Typed.code_box(state(%{}), :expression) == %{code: "lua", completions: :expression}

      assert Typed.code_box(state(%{"language" => "elixir"}), :loop) ==
               %{code: "elixir", completions: :loop}

      assert Typed.code_box(state(%{}, %{language: "elixir"}), :loop).code == "elixir"
    end

    test "a key no language has draws Lua's box" do
      assert Typed.code_box(state(%{"language" => "nope"}), :loop).code == "lua"
      assert MishkaAutomation.ScriptLanguages.editor(nil) == "lua"
    end

    test "the Done when and the loops take it from their form, each time they are drawn" do
      for {form, field, place} <- [
            {MishkaAutomation.Builder.GroupSetup, :join_expression, :expression},
            {MishkaAutomation.Builder.PipeSetup, :script, :loop},
            {MishkaAutomation.Builder.AddPipe, :script, :loop}
          ] do
        %{ui: %{extra: extra}} = MishkaGervaz.Resource.Info.Form.field(form, field)

        assert extra.(state(%{"language" => "elixir"})) == %{code: "elixir", completions: place}
      end
    end
  end

  test "a webhook trigger's empty choices show the values it runs with, never Choose" do
    settings = Typed.chosen(%{"verify" => "address"}, MishkaAutomation.Workflow.Trigger.Webhook)
    assert settings == %{"verify" => "address", "respond" => "started"}
    assert Typed.chosen(%{"respond" => "output"}, nil) == %{"respond" => "output"}
  end
end
