# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ElixirScriptTest do
  @moduledoc """
  Elixir as a script language on a site (#128): offered by its own plugin on
  `automation:script_languages`, off until a master turns it on for the site, written only with
  its own permission, and a Choose a path step in it fails at each limit with a telemetry
  `:failed` event naming the limit. It reads only the names its place hands it, so one site's
  code never reaches another site's data.
  """
  # The sites list is one global setting.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.{ElixirScript, ScriptLanguages}
  alias MishkaAutomation.Resources.Validations.ScriptWriter
  alias MishkaAutomation.StepType.Condition
  alias MishkaCmsCore.Settings

  @failed [:mishka_cms, :automation_script, :failed]
  @elixir_writer %{
    permissions: [
      %{name: "admin:dashboard:automation:script"},
      %{name: "admin:dashboard:automation:script_elixir"}
    ]
  }
  @lua_writer %{permissions: [%{name: "admin:dashboard:automation:script"}]}

  defp turn_on(site_id),
    do: {:ok, _value} = Settings.put(ScriptLanguages.sites_key(ElixirScript), [site_id])

  defp condition(code, site_id, input \\ %{}),
    do:
      Condition.run(
        %{settings: %{script: code, language: "elixir"}, input: %{"input" => input}},
        %{site_id: site_id}
      )

  test "Elixir is offered on the kind by its own plugin, with its permission pair" do
    assert {:ok, ElixirScript} = ScriptLanguages.fetch("elixir")
    assert MishkaAutomation.Plugins.values(ElixirScript).isolation == :in_vm

    names = Enum.map(MishkaAutomation.Provision.permissions(), &elem(&1, 0))
    assert "admin:dashboard:automation:script_elixir" in names
    assert "admin:api:automation:script_elixir" in names
  end

  test "it is off until a master turns it on for the site, and needs its own permission" do
    site_id = Ecto.UUID.generate()
    written = %{{:step, "c"} => {"elixir", "true"}}

    refute ScriptLanguages.on?(ElixirScript, site_id)
    assert ScriptLanguages.offered(site_id, @elixir_writer) == [{"Lua", "lua"}]

    assert unmarked(ScriptWriter.refused(written, %{}, @elixir_writer, %{}, site_id)) ==
             "Elixir is not on for this site: a master turns it on."

    assert {:error, %{message: "Elixir is not on for this site: a master turns it on."}} =
             condition("true", site_id)

    turn_on(site_id)

    assert ScriptLanguages.on?(ElixirScript, site_id)
    refute ScriptLanguages.on?(ElixirScript, Ecto.UUID.generate())
    assert {"Elixir", "elixir"} in ScriptLanguages.offered(site_id, @elixir_writer)
    assert ScriptLanguages.offered(site_id, @lua_writer) == [{"Lua", "lua"}]
    assert ScriptWriter.refused(written, %{}, @elixir_writer, %{}, site_id) == nil

    assert unmarked(ScriptWriter.refused(written, %{}, @lua_writer, %{}, site_id)) ==
             "Writing or changing Elixir code needs the permission admin:dashboard:automation:script_elixir."

    assert {:ok, %{outcome: "true"}} =
             condition("length(input.items) > 0", site_id, %{"items" => [1]})
  end

  describe "a Choose a path step in Elixir stops at each limit and tells it" do
    setup do
      site_id = Ecto.UUID.generate()
      turn_on(site_id)
      %{site_id: site_id, ref: watch_telemetry([@failed])}
    end

    test "the step budget", %{site_id: site_id, ref: ref} do
      assert {:error, %{message: "It took more than 1,000 steps and was stopped."}} =
               condition("Enum.map(1..2000, fn x -> x end) == []", site_id)

      assert_received {@failed, ^ref, %{duration: _},
                       %{language: "elixir", place: :expression, reason: :steps, limit: :steps}}
    end

    # The work below is cut by the memory limit after some hundreds of ms of CPU; with the default
    # 250 ms the two limits raced, and an idle node could reach memory first. A 1 ms limit is
    # reached long before the work could end or grow, whatever the node's load.
    test "the time limit", %{ref: ref} do
      slow = Enum.map_join(1..8, " + ", &"Integer.pow(7, 1_000_00#{&1})") <> " > 1"
      assert ElixirScript.Interpreter.defaults().time_ms == 250

      assert {:error, %{message: "It ran past its limit of 1 ms and was stopped."}} =
               ScriptLanguages.expression("elixir", slow, [], %{time_ms: 1})

      assert_received {@failed, ^ref, _measures,
                       %{language: "elixir", reason: :time, limit: :time}}
    end

    test "the memory limit", %{site_id: site_id, ref: ref} do
      assert {:error, %{message: "It used more than its 8 MB of memory and was stopped."}} =
               condition("length(Enum.to_list(1..10_000_000)) > 0", site_id)

      assert_received {@failed, ^ref, _measures,
                       %{language: "elixir", reason: :memory, limit: :memory}}
    end

    test "a call it may not make", %{site_id: site_id, ref: ref} do
      assert {:error,
              %{message: "It calls System.get_env/0, which an Elixir expression may not call."}} =
               condition("System.get_env() == %{}", site_id)

      assert_received {@failed, ^ref, _measures,
                       %{language: "elixir", reason: :refused, limit: nil}}
    end
  end

  test "code reads only the names its place hands it: no other site's data, no database" do
    one = Ecto.UUID.generate()
    other = Ecto.UUID.generate()
    {:ok, _value} = Settings.put(ScriptLanguages.sites_key(ElixirScript), [one, other])

    assert {:ok, %{outcome: "true"}} =
             condition(~S|input.secret == "one's"|, one, %{"secret" => "one's"})

    assert {:ok, %{outcome: "false"}} = condition(~S|input.secret == "one's"|, other)

    for code <- [
          "MishkaCmsCore.Repo.all(MishkaCmsCore.Runtime.Site)",
          ~S|Ash.read!(MishkaAutomation.Workflow)|,
          ~S|Application.get_env(:mishka_cms_core, :repo)|
        ] do
      assert {:error, %{message: "It calls " <> _rest}} = condition(code, other)
    end
  end
end
