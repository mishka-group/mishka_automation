# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ScriptLanguagesTest.Echo do
  @moduledoc false
  # A language whose expression is true only when its code is "yes"; "slow" fails on a limit.
  use MishkaAutomation.ScriptLanguage,
    key: "test.echo",
    label: "Echo",
    summary: "Says true for yes.",
    editor: "text",
    isolation: :in_vm,
    permissions: ~w(admin:dashboard:automation:script_echo admin:api:automation:script_echo)

  @impl true
  def check(code) when code in [nil, ""], do: {:error, :empty}
  def check(_code), do: :ok

  @impl true
  def expression("slow", _globals, _limits),
    do: {:error, %{reason: :time, limit: :time, message: "It ran past its time."}}

  def expression(code, _globals, _limits) do
    case check(code) do
      :ok -> {:ok, code == "yes"}
      failed -> failed
    end
  end
end

defmodule MishkaAutomation.Test.Hooks.EchoLanguage do
  @moduledoc false
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [MishkaAutomation.ScriptLanguagesTest.Echo]}}
end

defmodule MishkaAutomation.ScriptLanguagesTest do
  @moduledoc """
  The `:script_languages` plugin kind (#127): Lua is the core's language and the one a piece of
  code with no language is in; a language an extension adds on `automation:script_languages` is
  off for a site until a master names it, is written only with its own permission, and runs a
  Choose a path step, a loop and a Done when through the same door. A site with Lua alone sees no
  language choice.
  """
  # `plug_in/2` rebuilds a global event, and the sites list is one global setting.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Builder.Typed
  alias MishkaAutomation.JoinRule
  alias MishkaAutomation.Resources.Validations.ScriptWriter
  alias MishkaAutomation.{ScriptLanguages, StepType}
  alias MishkaAutomation.ScriptLanguagesTest.Echo
  alias MishkaAutomation.Workflow.Draft
  alias MishkaCmsCore.Settings

  @echo_writer %{
    permissions: [
      %{name: "admin:dashboard:automation:script"},
      %{name: "admin:dashboard:automation:script_echo"}
    ]
  }
  @lua_writer %{permissions: [%{name: "admin:dashboard:automation:script"}]}

  defp plug_echo, do: :ok = plug_in(:script_languages, MishkaAutomation.Test.Hooks.EchoLanguage)

  defp turn_on(site_id),
    do: {:ok, _value} = Settings.put(ScriptLanguages.sites_key(Echo), [site_id])

  test "Lua is the core's language, and code with no language is Lua" do
    assert {:ok, MishkaAutomation.ScriptLanguage.Lua} = ScriptLanguages.fetch(nil)
    assert {:ok, MishkaAutomation.ScriptLanguage.Lua} = ScriptLanguages.fetch("lua")
    assert ScriptLanguages.expression(nil, "1 < 2", []) == {:ok, true}
    assert ScriptLanguages.expression("nope", "1 < 2", []) == {:error, :unknown_language}
    assert ScriptLanguages.check("nope", "x") == {:error, :unknown_language}
  end

  test "a site with Lua alone sees no language choice" do
    site_id = Ecto.UUID.generate()
    offered = ScriptLanguages.offered(site_id, @echo_writer)

    assert offered == [{"Lua", "lua"}]
    refute Typed.languages?(%{defaults: %{languages: offered}})
    refute Typed.languages?(%{defaults: %{}})
  end

  test "an extension's language is offered once a master turns it on for the site, " <>
         "and only to a person with its permission" do
    plug_echo()
    site_id = Ecto.UUID.generate()

    assert ScriptLanguages.offered(site_id, @echo_writer) == [{"Lua", "lua"}]

    turn_on(site_id)

    assert ScriptLanguages.offered(site_id, @echo_writer) == [
             {"Lua", "lua"},
             {"Echo", "test.echo"}
           ]

    assert Typed.languages?(%{
             defaults: %{languages: ScriptLanguages.offered(site_id, @echo_writer)}
           })

    assert ScriptLanguages.offered(site_id, @lua_writer) == [{"Lua", "lua"}]
    assert ScriptLanguages.offered(Ecto.UUID.generate(), @echo_writer) == [{"Lua", "lua"}]

    # A piece of code already in Echo keeps its choice, so the form shows what it holds.
    assert {"Echo", "test.echo"} in ScriptLanguages.offered(nil, @lua_writer, "test.echo")
  end

  test "a save in a language is refused off its sites, without its permission, or unknown" do
    plug_echo()
    site_id = Ecto.UUID.generate()

    draft = %{
      "steps" => [
        %{
          "id" => "c",
          "type" => "condition",
          "settings" => %{"script" => "yes", "language" => "test.echo"}
        }
      ]
    }

    written = ScriptWriter.scripts(draft)
    assert written == %{{:step, "c"} => {"test.echo", "yes"}}

    assert unmarked(ScriptWriter.refused(written, %{}, @echo_writer, %{}, site_id)) ==
             "Echo is not on for this site: a master turns it on."

    turn_on(site_id)

    assert ScriptWriter.refused(written, %{}, @echo_writer, %{}, site_id) == nil

    assert unmarked(ScriptWriter.refused(written, %{}, @lua_writer, %{}, site_id)) ==
             "Writing or changing Echo code needs the permission admin:dashboard:automation:script_echo."

    # The same text moved from Lua to Echo is a write.
    lua =
      ScriptWriter.scripts(put_in(draft, ["steps", Access.at(0), "settings", "language"], nil))

    assert lua == %{{:step, "c"} => "yes"}
    assert ScriptWriter.written?(written, lua)

    unknown = %{{:step, "c"} => {"test.gone", "yes"}}

    assert unmarked(ScriptWriter.refused(unknown, %{}, @echo_writer, %{}, site_id)) ==
             "No script language test.gone is installed."
  end

  test "the rule that ends the ways of a group by code is a write too" do
    rules = %{"join" => "script", "join_options" => %{"expression" => "ok >= 1"}}
    group = %{"key" => "read", "name" => "Read", "rules" => %{"ways" => rules}}

    assert ScriptWriter.scripts(%{"groups" => [group]}) == %{{:ways, "read"} => "ok >= 1"}

    both = %{group | "rules" => Map.put(rules, "ways", rules)}

    assert ScriptWriter.scripts(%{"groups" => [both]}) ==
             %{{:group, "read"} => "ok >= 1", {:ways, "read"} => "ok >= 1"}
  end

  test "a Choose a path step, a loop and a Done when run their expression in their language" do
    plug_echo()
    site_id = Ecto.UUID.generate()
    turn_on(site_id)

    step = fn code ->
      StepType.Condition.run(
        %{settings: %{script: code, language: "test.echo"}, input: %{}},
        %{site_id: site_id}
      )
    end

    assert {:ok, %{outcome: "true"}} = step.("yes")
    assert {:ok, %{outcome: "false"}} = step.("no")

    assert {:error, %{message: "Echo is not on for this site: a master turns it on."}} =
             StepType.Condition.run(
               %{settings: %{script: "yes", language: "test.echo"}, input: %{}},
               %{site_id: Ecto.UUID.generate()}
             )

    counts = %{total: 2, needed: 2, ok: 2, refused: 0, failed: 0, open: 0}
    assert JoinRule.Script.holds?("yes", counts, "test.echo")
    refute JoinRule.Script.holds?("no", counts, "test.echo")

    draft = %{
      "meta" => %{"name" => "Echo loop"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "check", "name" => "Check"}],
      "steps" => [
        %{
          "id" => "check",
          "group" => "check",
          "type" => "condition",
          "name" => "Check",
          "settings" => %{"rules" => []}
        }
      ],
      "pipes" => [
        %{
          "from" => "check",
          "to" => "check",
          "on" => "true",
          "kind" => "script_loop",
          "max_visits" => 2,
          "script" => "yes",
          "language" => "test.echo"
        }
      ]
    }

    assert {:ok, compiled} = Draft.compile(draft)
    loop = Enum.find(compiled["steps"] || compiled.steps, &(field(&1, :id) == "pipe__1"))
    assert field(loop, :settings) == %{"script" => "yes", "language" => "test.echo"}
  end

  test "an expression that fails on a limit is told, naming its language and the limit" do
    plug_echo()
    ref = watch_telemetry([[:mishka_cms, :automation_script, :failed]])

    assert {:error, %{limit: :time}} = ScriptLanguages.expression("test.echo", "slow", [])

    assert_received {[:mishka_cms, :automation_script, :failed], ^ref, %{duration: _},
                     %{language: "test.echo", place: :expression, reason: :time, limit: :time}}

    assert ScriptLanguages.expression("test.echo", "", []) == {:error, :empty}
    refute_received {[:mishka_cms, :automation_script, :failed], ^ref, _measures, _meta}
  end

  test "Automation's install creates the permission pair of every language" do
    plug_echo()
    names = Enum.map(MishkaAutomation.Provision.permissions(), &elem(&1, 0))

    assert "admin:dashboard:automation:script_echo" in names
    assert "admin:api:automation:script_echo" in names
    assert Enum.count(names, &(&1 == "admin:dashboard:automation:script")) == 1
  end

  test "a language names its two whole permissions, the dashboard's first, and no other shape" do
    assert ScriptLanguages.permissions(MishkaAutomation.ScriptLanguagesTest.Echo) ==
             ~w(admin:dashboard:automation:script_echo admin:api:automation:script_echo)

    for wrong <- [
          ["script_echo"],
          ~w(admin:api:automation:script_echo admin:dashboard:automation:script_echo),
          ~w(admin:dashboard:blog:script_echo admin:api:blog:script_echo),
          ~w(admin:dashboard:automation:echo admin:api:automation:other)
        ] do
      assert {:error, _errors} =
               MishkaAutomation.ScriptLanguage.builder(%{
                 key: "test.wrong",
                 label: "Wrong",
                 summary: "Never runs.",
                 editor: "text",
                 isolation: :in_vm,
                 permissions: wrong
               }),
             inspect(wrong)
    end
  end

  describe "a master's save of a language's sites" do
    setup do
      plug_echo()
      key = ScriptLanguages.sites_key(Echo)
      {:ok, _none} = Settings.put(key, [])
      on_exit(fn -> Settings.put(key, []) end)

      %{
        master: create_user_with_permissions!(["admin:dashboard:*"]),
        site: create_site!(name: "Echo shop", host: "echo-shop.localhost", active: true)
      }
    end

    defp sites!(actor, list, ids) do
      MishkaAutomation.Settings.SitesForm
      |> Ash.Changeset.for_create(:save, %{list: list, site_ids: ids}, actor: actor)
      |> Ash.create()
    end

    defp script_lines(opts \\ %{}) do
      opts
      |> Map.put(:resource, to_string(MishkaAutomation.ScriptSitesChange))
      |> MishkaCmsCore.Activity.Query.page()
    end

    defp script_rows do
      MishkaAutomation.ScriptSitesChange
      |> Ash.read!(authorize?: false)
      |> Enum.sort_by(& &1.at, DateTime)
      |> Enum.map(&{&1.language, &1.from, &1.to, &1.added, &1.removed, &1.by_id})
    end

    test "is a line of the activity log, with who and the sites put on and taken off", ctx do
      %{master: master, site: site} = ctx

      assert {:ok, _on} = sites!(master, "script:test.echo", [site.id])
      assert Settings.get(ScriptLanguages.sites_key(Echo), []) == [site.id]
      assert {:ok, _off} = sites!(master, "script:test.echo", [])

      assert script_rows() == [
               {"test.echo", 0, 1, [site.id], [], master.id},
               {"test.echo", 1, 0, [], [site.id], master.id}
             ]

      assert [off, on] = script_lines()
      assert on.user_id == master.id
      assert unmarked(on.message) == "Echo: one site may write it (was 0). Put on: #{site.name}."

      assert unmarked(off.message) ==
               "Echo: 0 sites may write it (was 1). Taken off: #{site.name}."

      assert on.link == MishkaAutomationWeb.Routes.settings_path("scripts")

      assert script_lines(%{site_id: site.id}) == []
    end

    test "a language on by default, an unknown one, or a site admin is refused, and nothing is kept",
         ctx do
      admin =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      assert {:error, %Ash.Error.Forbidden{}} = sites!(ctx.master, "script:lua", [ctx.site.id])
      assert {:error, %Ash.Error.Forbidden{}} = sites!(ctx.master, "script:nope", [ctx.site.id])

      assert {:error, %Ash.Error.Forbidden{}} =
               MishkaAutomation.change_script_sites("test.echo", [ctx.site.id], actor: admin)

      assert Settings.get(ScriptLanguages.sites_key(Echo), []) == []
      assert script_rows() == []
    end
  end

  defp field(map, key), do: Map.get(map, key) || Map.get(map, to_string(key))
end
