# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.CallArgumentsTest do
  @moduledoc """
  What `describe_tool` tells a client to send is what `call_tool` takes: every read tool's schema
  names `filter`, `sort`, `limit`, `offset` and `result_type` (a read of one record, its `get_by`
  fields instead), and a call with each of them answers; an action's inputs travel under `"input"` and a record to change by its `"id"`. A
  failed call answers a short sentence, never the error's text with its stack.
  """
  # The test's tools are plugins on global events, and the settings cache is the node's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Hub.{Call, Caller, Catalog, Tool}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.Hooks.{HubOperations, HubTools}
  alias MishkaAutomation.Tools
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions

  setup do
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = plug_in("hub:tools", HubTools)
    site = create_site!()
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    master = create_user_with_permissions!(["*"])

    {:ok, caller} =
      Caller.builder(%{user: master, site_id: site.id, group: "all", read_only: false})

    %{site: site, master: master, caller: caller}
  end

  defp schema(tool),
    do: tool |> Tool.ash_tool() |> AshAi.Tools.parameter_schema(strict: false)

  defp reads(caller),
    do:
      Enum.filter(
        Catalog.for(caller, "all"),
        &(&1.risk == :read and &1.get_by == [] and read_action?(&1))
      )

  defp read_action?(tool),
    do: Ash.Resource.Info.action(tool.resource, tool.action).type == :read

  test "every read tool's schema offers the read options, and a call with each of them answers",
       ctx do
    tools = reads(ctx.caller)
    assert Enum.any?(tools, &(&1.name == "runtime:page:read"))

    for tool <- tools do
      properties = schema(tool)["properties"]

      for option <- ~w(filter sort limit offset result_type),
          do: assert(Map.has_key?(properties, option), "#{tool.name} offers no #{option}")

      args = %{
        "limit" => 1,
        "offset" => 0,
        "sort" => [%{"field" => "id", "direction" => "desc"}],
        "filter" => [%{"field" => "id", "operator" => "eq", "value" => Ecto.UUID.generate()}]
      }

      assert {:ok, %{"records" => [], "more" => false}} = Call.run(ctx.caller, tool.name, args),
             "#{tool.name} refused the options its schema offers"

      assert {:ok, %{"result" => count}} =
               Call.run(ctx.caller, tool.name, %{"result_type" => "count"})

      assert is_integer(count)
    end
  end

  test "a read filters by language, pages by limit and says there are more", ctx do
    for language <- ~w(en en de),
        do: create_page!(site_id: ctx.site.id, language: language)

    language = fn value -> [%{"field" => "language", "operator" => "eq", "value" => value}] end

    assert {:ok, %{"records" => [%{"language" => "de"}], "more" => false}} =
             Call.run(ctx.caller, "runtime:page:read", %{"filter" => language.("de")})

    assert {:ok, %{"records" => [%{"language" => "en"}], "more" => true}} =
             Call.run(ctx.caller, "runtime:page:read", %{
               "filter" => language.("en"),
               "limit" => 1
             })
  end

  test "a write takes its inputs under input, and a change names its record by id", ctx do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

    {:ok, _} =
      StandIns.set_tool_policy(admin, ctx.site.id, Tools.of("hub_test:project:update"), :alone)

    assert {:ok, %{"id" => id, "name" => "Hub made"}} =
             Call.run(ctx.caller, "hub_test:project:create", %{"input" => %{"name" => "Hub made"}})

    assert {:ok, %{"id" => ^id, "name" => "Hub renamed"}} =
             Call.run(ctx.caller, "hub_test:project:update", %{
               "id" => id,
               "input" => %{"name" => "Hub renamed"}
             })
  end

  test "a failed call answers a short sentence with no module, path or stack", ctx do
    assert {:failed, sentence} =
             Call.run(ctx.caller, "hub_test:project:create", %{"input" => %{"name" => ""}})

    refute sentence =~ ~r/Elixir\.|\.ex:|deps\/|lib\/|Bread Crumbs|\*\* \(/
    assert String.length(sentence) < 300

    assert {:failed, unknown} =
             Call.run(ctx.caller, "hub_test:project:create", %{"input" => %{"nope" => 1}})

    refute unknown =~ ~r/Elixir\.|\.ex:|deps\/|lib\//
  end

  describe "strict options" do
    setup ctx do
      for language <- ~w(en de), do: create_page!(site_id: ctx.site.id, language: language)
      :ok
    end

    @tag :capture_log
    test "a key beside a proper input is refused by its name, never dropped, and nothing runs",
         ctx do
      for {args, named} <- [
            {%{"input" => %{}, "limit" => 1, "status" => "draft"}, "status"},
            {%{"input" => %{}, "language" => "de"}, "language"},
            {%{"input" => %{}, "context" => %{"shared" => %{}}, "zz" => 1}, "context, zz"}
          ] do
        {answer, read} = queries(fn -> Call.run(ctx.caller, "runtime:page:read", args) end)

        assert {:failed, sentence} = answer
        assert sentence == "#{named} was sent beside input. Put every argument inside input."
        refute "pages" in read
      end
    end

    test "MCP's own _meta passes beside input and flat", ctx do
      for args <- [
            %{"input" => %{}, "limit" => 1, "_meta" => %{"progressToken" => 1}},
            %{"limit" => 1, "_meta" => %{"progressToken" => 1}}
          ] do
        assert {:ok, %{"records" => [_one]}} = Call.run(ctx.caller, "runtime:page:read", args)
      end
    end

    @tag :capture_log
    test "a limit or offset that is not a whole number from 0 to 10000 is refused, naming it",
         ctx do
      for {key, value} <- [
            {"limit", -1},
            {"limit", 10_001},
            {"limit", "5"},
            {"limit", 1.5},
            {"offset", -3},
            {"offset", 1_000_000},
            {"offset", "x"}
          ] do
        assert {:failed, sentence} = Call.run(ctx.caller, "runtime:page:read", %{key => value})
        assert sentence =~ key
      end

      assert {:ok, %{"records" => [_one]}} =
               Call.run(ctx.caller, "runtime:page:read", %{"limit" => 1, "offset" => 1})
    end

    @tag :capture_log
    test "a filter that is not an object or a list, or is too deep, and a long sort are refused",
         ctx do
      deep = Enum.reduce(1..40, "de", fn _level, inner -> %{"and" => inner} end)

      for {args, named} <- [
            {%{"filter" => "language == 'de'"}, "filter"},
            {%{"filter" => deep}, "filter is too big"},
            {%{"sort" => List.duplicate(%{"field" => "title"}, 21)}, "sort"},
            {%{"result_type" => String.duplicate("x", 65)}, "result_type"}
          ] do
        assert {:failed, sentence} = Call.run(ctx.caller, "runtime:page:read", args)
        assert sentence =~ named
      end
    end

    test "the strict checks add no query", ctx do
      args = %{"input" => %{}, "limit" => 1}
      Call.run(ctx.caller, "runtime:page:read", args)

      {_ok, checked} = queries(fn -> Call.run(ctx.caller, "runtime:page:read", args) end)

      {_ok, flat} =
        queries(fn -> Call.run(ctx.caller, "runtime:page:read", %{"limit" => 1}) end)

      assert length(checked) == length(flat)
    end
  end
end
