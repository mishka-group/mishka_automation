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
end
