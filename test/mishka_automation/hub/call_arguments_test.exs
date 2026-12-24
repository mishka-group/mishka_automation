# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.CallArgumentsTest do
  @moduledoc """
  What `describe_tool` tells a client to send is what `call_tool` takes: every read tool's schema
  names `filter`, `sort`, `limit`, `offset` and `result_type` (a read of one record, its `get_by`
  fields instead), and a call with each of them answers; an action's inputs travel under `"input"` and a record to change by its `"id"`. A
  failed call answers a short sentence, never the error's text with its stack. Input a tool does
  not take is refused (`{:refused, {:invalid, sentence, table}}`, the table naming the code and the key), one `refused` row that keeps the
  sentence, worded for what the tool takes.
  """
  # The test's tools are plugins on global events, and the settings cache is the node's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Hub.{Call, Caller, Catalog, Error, Tool}
  alias MishkaAutomation.HubCall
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

  # The hand-written reads; a derived read's options follow its own action (ADR 0026).
  defp reads(caller),
    do:
      Enum.filter(
        Catalog.for(caller, "all"),
        &(&1.risk == :read and &1.get_by == [] and not &1.derived and read_action?(&1))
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

  test "describe_tool names input required only when one of its own arguments is", ctx do
    shapes =
      for tool <- Catalog.for(ctx.caller, "all"),
          schema = Tool.schema(tool),
          %{} = input <- [schema["properties"]["input"]],
          do: %{
            name: tool.name,
            own?: input["required"] != [],
            required?: "input" in schema["required"],
            paged?: Map.has_key?(schema["properties"], "limit")
          }

    assert Enum.all?(shapes, &(&1.own? == &1.required?))
    assert %{required?: true} = Enum.find(shapes, &(&1.name == "hub_test:project:create"))
    assert %{name: read} = Enum.find(shapes, &(&1.paged? and not &1.own?))
    assert {:ok, %{"more" => _more}} = Call.run(ctx.caller, read, %{"limit" => 1})
  end

  test "a filter or a sort on a field the read does not take is told the fields it takes", ctx do
    for {option, args} <- [
          {"filter", %{"filter" => [%{"field" => "nope", "operator" => "eq", "value" => "x"}]}},
          {"sort", %{"sort" => [%{"field" => "nope"}]}}
        ] do
      assert {:failed, sentence} = Call.run(ctx.caller, "runtime:page:read", args)
      assert [_ash, taken] = String.split(sentence, " #{option} takes ")
      assert "title" in (taken |> String.split([", ", " and "]))
    end
  end

  @tag :capture_log
  test "a refused field of a filter or a sort is one clear sentence", ctx do
    for {option, args} <- [
          {"filter", %{"filter" => [%{"field" => "nope", "operator" => "eq", "value" => "x"}]}},
          {"sort", %{"sort" => ["-nope"]}}
        ] do
      answer = Call.run(ctx.caller, "runtime:page:read", args)
      assert %{"errors" => [%{"code" => "unknown_field", "message" => said}]} = Error.of(answer)

      assert said =~
               ~r/^#{option} names nope, which this tool does not take\. #{option} takes id, /
    end

    wrong = %{"filter" => [%{"field" => "title", "operator" => "nearby", "value" => "x"}]}
    answer = Call.run(ctx.caller, "runtime:page:read", wrong)
    assert %{"errors" => [%{"message" => said}]} = Error.of(answer)
    assert said =~ ~r/^A filter does not take nearby\. title takes /
  end

  describe "the shape of a read's options" do
    @reads ["runtime:page:read", "automation:workflow:read", "blog:blog_post:read"]

    test "a sort is taken as names too, a minus the last first", ctx do
      full = [%{"field" => "name", "direction" => "desc"}]

      own = [actor: ctx.master, tenant: ctx.site.id]
      project = create_project!([], own)
      for name <- ~w(b a c), do: create_workflow!([name: name, project_id: project.id], own)

      names = fn sort ->
        assert {:ok, %{"records" => records}} =
                 Call.run(ctx.caller, "automation:workflow:read", %{
                   "sort" => sort,
                   "fields" => ["name"]
                 })

        Enum.map(records, & &1["name"])
      end

      assert ["c", "b", "a"] = last_first = names.(full)

      for same <- [
            ["-name"],
            "-name",
            %{"field" => "name", "direction" => "DESC"},
            ["-name", "id"],
            "-name,id"
          ],
          do: assert(names.(same) == last_first, inspect(same))

      for sort <- [["name"], ["+name"], "name", [%{"field" => "name"}]],
          do: assert(names.(sort) == Enum.reverse(last_first), inspect(sort))
    end

    test "a wrong shape of any option is refused in words that show the right one", ctx do
      wrong = %{
        "sort" => [
          5,
          [5],
          [nil],
          [["name"]],
          [%{"name" => "asc"}],
          [%{"field" => nil}],
          [%{"field" => "id", "direction" => "up"}],
          [%{"field" => "id", "direction" => 1}],
          [""]
        ],
        "filter" => [
          "id == 1",
          7,
          ["id"],
          [nil],
          [["id"]],
          %{"field" => "id"},
          %{"field" => "id", "value" => "x"},
          %{"field" => "id", "operator" => "eq"},
          %{"field" => 1, "operator" => "eq", "value" => 1},
          %{"field" => "id", "operator" => 1, "value" => 1},
          %{"and" => "id"},
          %{"or" => [5]},
          %{"not" => nil}
        ],
        "limit" => ["ten", -1, 0, 1.5, [1], %{"value" => 1}],
        "offset" => ["ten", -1, 1.5, [1], %{}],
        "include" => ["author", 5, %{"author" => true}, [5], [nil], [%{"author" => []}]],
        "fields" => ["title", 5, [5], [nil], [["title"]], %{"page" => 5}]
      }

      tools = Enum.filter(Catalog.for(ctx.caller, "all"), &(&1.name in @reads))
      assert [_one, _two | _more] = tools
      caller = %{ctx.caller | calls_a_minute: 100_000}
      minute = "automation.hub.calls_per_minute"
      {:ok, _set} = MishkaCmsCore.Settings.put(minute, 100_000, site_id: ctx.site.id)

      for tool <- tools, {option, values} <- wrong, value <- values do
        answer = Call.run(caller, tool.name, %{option => value})
        about = "#{tool.name} #{option} #{inspect(value)}"

        assert {:refused, {:invalid, sentence, table}} = answer, about
        assert %{"errors" => [%{"fields" => [field | _more]} | _rest]} = table, about
        assert field |> String.split(".") |> hd() == option, about
        assert sentence =~ option, about
      end

      {:refused, {:invalid, sentence, _table}} =
        Call.run(caller, "runtime:page:read", %{"sort" => 5})

      assert sentence =~ ~r/\[\{.*"field":/
      assert sentence =~ ~s(["-)
    end

    test "a filter's odd values are answered in words, never as an error of the tool", ctx do
      for filter <- [
            %{"id" => 5},
            %{"id" => %{"eq" => %{}}},
            %{"id" => %{"in" => 5}},
            %{"id" => [1, 2]},
            %{"title" => %{"contains" => [1]}},
            %{"" => 1},
            %{"title" => nil},
            [%{"field" => "title", "operator" => "in", "value" => "x"}],
            [%{"field" => "", "operator" => "eq", "value" => "x"}],
            [%{"field" => "id", "operator" => "is_nil", "value" => "maybe"}]
          ] do
        answer = Call.run(ctx.caller, "runtime:page:read", %{"filter" => filter})

        case answer do
          {:ok, _records} -> :ok
          refused -> refute "unknown" in codes(refused), inspect({filter, refused})
        end
      end
    end

    defp codes(answer), do: answer |> Error.of() |> Map.fetch!("errors") |> Enum.map(& &1["code"])
  end

  test "a read says which operators each of its fields takes, a list's apart from a text's" do
    asked = %Tool{name: "t", resource: MishkaAutomation.Workflow, action: :read}
    text = Tool.schema(asked)["properties"]["filter"]["description"]
    [_before, operators, _fields] = String.split(text, ["Operators: ", " For 'is_nil'"])

    [most | groups] = String.split(operators, ~r/\.\s*/, trim: true)
    assert most =~ ~r/^eq, .*greater_than/
    refute most =~ "contains"

    assert Enum.any?(groups, &(&1 =~ ~r/connections.* take only has, is_nil$/))
    assert Enum.any?(groups, &(&1 =~ ~r/^.*\bname\b.* also take contains, /))

    assert Tool.operators(MishkaAutomation.Workflow, "connections") == ["has", "is_nil"]
    assert "contains" in Tool.operators(MishkaAutomation.Workflow, "name")
    assert Tool.operators(MishkaAutomation.Workflow, "nope") == []
  end

  test "every operator a field is said to take is one its read runs", ctx do
    values = %{"connections" => "shop", "name" => "a", "state" => "draft", "level" => 1}
    read = "automation:workflow:read"

    for {field, value} <- values,
        operator <- Tool.operators(MishkaAutomation.Workflow, field) do
      value =
        case operator do
          "is_nil" -> false
          "in" -> [value]
          _one -> value
        end

      filter = %{"field" => field, "operator" => operator, "value" => value}

      assert {:ok, %{"records" => []}} =
               Call.run(ctx.caller, read, %{"filter" => filter, "fields" => ["id"]}),
             "#{field} #{operator}"
    end
  end

  test "an operator a field does not take is told the ones it does, inside a group too", ctx do
    for operator <- ~w(contains in) do
      asked = %{"field" => "connections", "operator" => operator, "value" => "shop"}
      other = %{"field" => "name", "operator" => "eq", "value" => "Desk"}

      for filter <- [asked, [asked], %{"and" => [other, %{"or" => [asked]}]}] do
        assert {:failed, sentence} =
                 Call.run(ctx.caller, "automation:workflow:read", %{"filter" => filter})

        assert unmarked(sentence) =~ "connections takes has, is_nil."
        refute unmarked(sentence) =~ "name takes"
      end
    end
  end

  test "a failed call answers a short sentence with no module, path or stack", ctx do
    assert {:failed, sentence} =
             Call.run(ctx.caller, "hub_test:project:create", %{"input" => %{"name" => ""}})

    refute sentence =~ ~r/Elixir\.|\.ex:|deps\/|lib\/|Bread Crumbs|\*\* \(/
    assert String.length(sentence) < 300

    assert {:refused, {:invalid, unknown, _table}} =
             Call.run(ctx.caller, "hub_test:project:create", %{"input" => %{"nope" => 1}})

    refute unknown =~ ~r/Elixir\.|\.ex:|deps\/|lib\//
  end

  defp rows(ctx), do: Ash.read!(HubCall, authorize?: false, tenant: ctx.site.id)

  describe "a key the tool does not take, said for what it takes" do
    test "with its own arguments and options, only one of them, or nothing" do
      own = ["name", "description"]
      options = ["limit"]

      assert Call.unknown("t:x:y", ["zz"], ["zz"], own, options) ==
               ~s(t:x:y does not take zz; the call sent zz. Send its own arguments \(name, description\) under "input" as describe_tool shows them, or all at the top level, beside its options \(limit\).)

      assert Call.unknown("t:x:y", ["zz"], ["zz"], own, []) ==
               ~s(t:x:y does not take zz; the call sent zz. Send its own arguments \(name, description\) under "input" as describe_tool shows them, or all at the top level.)

      assert Call.unknown("t:x:y", ["zz"], ["zz"], [], options) ==
               "t:x:y does not take zz; the call sent zz. It takes no arguments of its own, only its options (limit)."

      assert Call.unknown("t:x:y", ["zz"], ["zz"], [], []) ==
               "t:x:y does not take zz; the call sent zz. It takes no arguments."
    end

    @tag :capture_log
    test "its own arguments name the required ones first, then the rest by name", ctx do
      assert {:refused, {:invalid, sentence, _table}} =
               Call.run(ctx.caller, "hub_test:project:create", %{"input" => %{"nope" => 1}})

      assert sentence =~ "Send its own arguments (name, description)"
    end

    @tag :capture_log
    test "a read of one record by its id, sent under input, is told plainly that id goes at the top level",
         ctx do
      for name <- ["runs.read", "workflows.read"] do
        assert {:refused, {:invalid, sentence, _table}} =
                 Call.run(ctx.caller, name, %{"input" => %{"id" => Ecto.UUID.generate()}})

        assert sentence ==
                 ~s(#{name} takes id at the top level, not under "input": send {"id": "…"}.)
      end
    end

    test "names are cut to 64 letters, lose their control letters, and at most ten are said" do
      sent = [String.duplicate("k", 100) <> "\n" | for(n <- 1..30, do: "key#{n}")]
      sentence = Call.unknown("t:x:y", sent, sent, [], [])

      refute sentence =~ "\n"
      refute sentence =~ String.duplicate("k", 65)
      [_tool, said | _rest] = String.split(sentence, ~r/take |; the call sent /)
      assert said |> String.split(", ") |> length() == 10
    end

    @tag :capture_log
    test "a read with no own arguments says it takes only its options, and its row is refused",
         ctx do
      assert {:refused, {:invalid, sentence, _table}} =
               Call.run(ctx.caller, "runtime:page:read", %{"zz" => 1})

      assert sentence =~ "runtime:page:read does not take zz; the call sent zz."
      assert sentence =~ "It takes no arguments of its own, only its options ("
      refute sentence =~ "(-)"

      assert [%HubCall{outcome: :refused, reason: "invalid", tool: "runtime:page:read"} = row] =
               rows(ctx)

      assert HubCall.refusal(row) == sentence
    end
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

        assert {:refused, {:invalid, sentence, _table}} = answer
        assert sentence == "#{named} was sent beside input. Put every argument inside input."
        refute "pages" in read
      end

      assert ctx |> rows() |> Enum.map(&{&1.outcome, &1.reason}) ==
               List.duplicate({:refused, "invalid"}, 3)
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
    test "a limit that is not a whole number from 1 to the read's page size, or an offset not one from 0 to 10000, is refused, naming its bounds",
         ctx do
      [read] = for %{name: "runtime:page:read"} = tool <- Catalog.tools(), do: tool
      most = read |> Tool.for_caller(ctx.caller) |> Tool.page_size()
      page = "1 to #{most}"

      for {key, value, bounds} <- [
            {"limit", -1, page},
            {"limit", 0, page},
            {"limit", most + 1, page},
            {"limit", 50_000, page},
            {"limit", "5", "1 to 10000"},
            {"limit", 1.5, "1 to 10000"},
            {"offset", -3, "0 to 10000"},
            {"offset", 1_000_000, "0 to 10000"},
            {"offset", "x", "0 to 10000"}
          ] do
        assert {:refused, {:invalid, sentence, _table}} =
                 Call.run(ctx.caller, "runtime:page:read", %{key => value})

        assert sentence == "#{key} must be a whole number from #{bounds}."
      end

      assert {:ok, %{"records" => [_one]}} =
               Call.run(ctx.caller, "runtime:page:read", %{"limit" => 1, "offset" => 1})
    end

    @tag :capture_log
    test "a filter that is not an object or a list, or is too deep, and a long sort are refused",
         ctx do
      deep = Enum.reduce(1..40, "de", fn _level, inner -> %{"and" => inner} end)

      for {args, named} <- [
            {%{"filter" => "language == 'de'"}, "filter is a JSON object or a list."},
            {%{"filter" => deep}, "filter is too big"},
            {%{"sort" => List.duplicate(%{"field" => "title"}, 21)},
             "sort holds at most 20 items."},
            {%{"result_type" => String.duplicate("x", 65)}, "result_type"}
          ] do
        assert {:refused, {:invalid, sentence, _table}} =
                 Call.run(ctx.caller, "runtime:page:read", args)

        assert sentence =~ named
      end
    end

    @tag :capture_log
    test "each of the door's own argument refusals keeps its code and the key it is about",
         ctx do
      for {name, args, code, fields} <- [
            {"hub_test:project:create", %{"input" => %{"nope" => 1}}, "unknown_key",
             ["input.nope"]},
            {"hub_test:project:read", %{"input" => %{}, "status" => "draft"}, "unknown_key",
             ["status"]},
            {"runtime:page:read", %{"limit" => 50_000}, "out_of_range", ["limit"]},
            {"runtime:page:read", %{"sort" => List.duplicate(%{"field" => "title"}, 21)},
             "too_long", ["sort"]},
            {"runtime:page:read", %{"fields" => ["title", "nope"]}, "unknown_field", ["fields"]},
            {"runtime:page:read", %{"site" => "nowhere.example.com"}, "not_found", ["site"]}
          ] do
        answer = Call.run(ctx.caller, name, args)

        assert %{"class" => "invalid", "errors" => [%{"code" => ^code, "fields" => ^fields}]} =
                 Error.of(answer),
               "#{name} #{inspect(args)}"

        assert {:refused, {:invalid, sentence, _table}} = answer
        assert Error.sentence_of(Error.of(answer)) == sentence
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
