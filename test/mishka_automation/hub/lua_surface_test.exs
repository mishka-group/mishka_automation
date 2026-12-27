# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.LuaSurfaceTest do
  @moduledoc """
  Code mode reads the caller's own catalogue (#202, ADR 0029): `lua_docs` in its three modes,
  the namespaces under `cms` over `hub.call`, `fields` on a read, errors by code, a master's
  `site`, and the sandbox's limits with the namespaces loaded. Written with the kit an
  extension's suite uses (`MishkaAutomation.Test.HubLua`).
  """
  # The test's tools are plugins on global events, and the kept surfaces are the node's.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase

  require Ash.Query

  import MishkaAutomation.Test.HubLua

  alias MishkaAutomation.Hub.Lua.Docs
  alias MishkaAutomation.Hub.Rules
  alias MishkaAutomation.HubCall
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.Hooks.{HubLedgerActions, HubManyTools, HubOperations, HubTools}
  alias MishkaAutomation.Test.HubLedger.Entry
  alias MishkaAutomation.Tools
  alias MishkaCmsCore.Agent.{Actions, Operation}
  alias MishkaCmsCore.Settings
  alias MishkaCmsCore.Test.Factory

  @moduletag :capture_log
  @read "hub_ledger:entry:read"
  @create "hub_ledger:entry:create"

  setup do
    :ok = plug_in(Actions.event(), HubLedgerActions)
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = plug_in("hub:tools", HubTools)
    people = people!(["admin:dashboard:automation:*"])
    {:ok, _} = StandIns.set_tool_policy(people.admin, people.site.id, Tools.of(@create), :alone)

    for {site, title} <- [{people.site, "Mine"}, {people.other, "Theirs"}],
        do: Ash.Seed.seed!(Entry, %{site_id: site.id, title: title, note: "for masters"})

    Map.put(people, :user, Factory.create_user_with_permissions!([], site_id: people.site.id))
  end

  defp staff(ctx, opts \\ []),
    do: caller(ctx.admin, ctx.site.id, Keyword.merge([group: "all", read_only: false], opts))

  defp master(ctx), do: caller(ctx.master, ctx.site.id, group: "dev", read_only: false)
  defp site_user(ctx), do: caller(ctx.user, ctx.site.id, group: "account")

  defp rows(ctx, tool),
    do:
      HubCall
      |> Ash.Query.filter(tool == ^tool)
      |> Ash.Query.sort(inserted_at: :asc)
      |> Ash.read!(authorize?: false, tenant: ctx.site.id)

  describe "lua_docs" do
    test "the index names the namespaces, their counts and the topics; a name reads one page",
         ctx do
      assert %{"status" => "ok", "count" => count, "topics" => topics, "namespaces" => spaces} =
               lua_docs(staff(ctx))

      assert "errors" in topics and "fields" in topics
      assert %{"name" => "cms.hub_ledger", "tools" => ledger} = find(spaces, "cms.hub_ledger")
      assert ledger >= 2 and count >= ledger

      assert %{"namespaces" => [%{"name" => "cms.hub_ledger.entry"} | _rest]} =
               lua_docs(staff(ctx), "cms.hub_ledger")

      page = lua_docs(staff(ctx), "cms.hub_ledger.entry")
      assert @read in docs_tools(page) and @create in docs_tools(page)

      assert %{"lua" => "cms.hub_ledger.entry.read", "summary" => _summary} =
               find(page["tools"], @read)

      for name <- [@read, "cms.hub_ledger.entry.read"] do
        assert %{"status" => "ok", "name" => @read, "arguments" => arguments} =
                 lua_docs(staff(ctx), name)

        assert "title" in get_in(arguments, ["properties", "fields", "items", "enum"])
      end

      assert %{"topic" => "sites", "text" => master_text} = lua_docs(master(ctx), "sites")
      assert %{"topic" => "sites", "text" => staff_text} = lua_docs(staff(ctx), "sites")
      assert master_text != staff_text

      assert %{"errors" => [%{"code" => "not_found", "message" => _hint}]} =
               lua_docs(staff(ctx), "cms.nothing_here")
    end

    test "search ranks the caller's tools by their words, and costs no query once kept", ctx do
      caller = staff(ctx)

      assert %{"tools" => [%{"name" => "hub_ledger:entry:" <> _} | _]} =
               lua_search(caller, "entry")

      {answers, queried} =
        queries(fn ->
          [
            lua_docs(caller),
            lua_docs(caller, "cms.hub_ledger.entry"),
            lua_search(caller, "entry")
          ]
        end)

      assert Enum.all?(answers, &(&1["status"] == "ok"))
      assert queried == []
    end

    test "name and search together are refused, nothing answered", ctx do
      assert {:error, %Ash.Error.Invalid{}} =
               MishkaAutomation.HubDoor
               |> Ash.ActionInput.for_action(:lua_docs, %{name: "errors", search: "entry"},
                 actor: ctx.admin,
                 tenant: ctx.site.id,
                 context: %{hub_caller: staff(ctx)}
               )
               |> Ash.run_action()
    end

    test "a site user reads only its own tools: staff tools are in no mode", ctx do
      user = site_user(ctx)
      assert %{"namespaces" => spaces} = lua_docs(user)
      assert Enum.map(spaces, & &1["name"]) == ["cms.hub_test"]
      assert ["hub_test.my_projects"] = docs_tools(lua_docs(user, "cms.hub_test"))

      for tool <- [@read, @create], do: assert_hidden(user, tool)
    end

    test "a Never tool and a read-only key's change are in no mode and no namespace", ctx do
      {:ok, _} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@create), :never)
      Docs.forget()

      assert_hidden(staff(ctx), @create)
      assert_hidden(staff(ctx, read_only: true, client_id: Ecto.UUID.generate()), @create)
      assert @read in docs_tools(lua_docs(staff(ctx), "cms.hub_ledger.entry"))
    end
  end

  describe "namespaces" do
    test "a namespace call leaves the same call-log row as hub.call, and lists its tools", ctx do
      answer =
        lua_eval(staff(ctx), ~S"""
        local a = cms.hub_ledger.entry.read{}
        local b = hub.call("hub_ledger:entry:read", {})
        local names = {}
        for name in pairs(cms.hub_ledger.entry) do names[#names + 1] = name end
        table.sort(names)
        return { a = #a.records, b = #b.records, names = names }
        """)

      assert %{"status" => "ok", "result" => %{"a" => 1, "b" => 1, "names" => names}} = answer
      assert "read" in names and "create" in names
      assert ran(answer) == [@read, @read]

      assert [one, two] = rows(ctx, @read)
      assert {one.outcome, one.user_id, one.args} == {two.outcome, two.user_id, two.args}
    end

    test "a call with a colon or two tables raises", ctx do
      for code <- [
            "return cms.hub_ledger.entry:read{}",
            "return cms.hub_ledger.entry.read({}, {})"
          ],
          do: assert(%{"errors" => [%{"code" => "script"}]} = lua_eval(staff(ctx), code))
    end

    test "the caller's calls a minute hold: past them a namespace call answers slow_down", ctx do
      lua_eval(staff(ctx, calls_a_minute: 2), ~S"""
      cms.hub_ledger.entry.read{}
      local _, err = cms.hub_ledger.entry.read{}
      return err
      """)
      |> assert_error_code("slow_down")
      |> then(&assert(&1["errors"] |> hd() |> Map.fetch!("wait_ms") > 0))
    end
  end

  describe "fields" do
    test "a read through a namespace answers the named fields and the id; a forbidden one is absent",
         ctx do
      script = ~S"""
      local page = assert(cms.hub_ledger.entry.read{ fields = { "title", "note" } })
      local keys = {}
      for key in pairs(page.records[1]) do keys[#keys + 1] = key end
      table.sort(keys)
      return keys
      """

      assert %{"result" => ["id", "title"]} = lua_eval(staff(ctx), script)
      assert %{"result" => ["id", "note", "title"]} = lua_eval(master(ctx), script)
    end
  end

  describe "errors by code" do
    test "each refusal answers nil and a table with its stable code", ctx do
      say = fn caller, call -> lua_eval(caller, "local _, err = #{call}\nreturn err") end

      say.(staff(ctx), ~S|hub.call("hub_ledger:nope:read", {})|)
      |> assert_error_code("not_found")
      |> then(&assert(&1["class"] == "not_found"))

      say.(staff(ctx), ~S|cms.hub_ledger.entry.read{ fields = { "secret" } }|)
      |> assert_error_code("unknown_field")
      |> then(&assert(%{"class" => "invalid", "errors" => [%{"fields" => ["fields"]}]} = &1))

      say.(staff(ctx), ~S|cms.hub_ledger.entry.read{ limit = 500 }|)
      |> assert_error_code("out_of_range")
      |> then(&assert(%{"errors" => [%{"fields" => ["limit"]}]} = &1))

      say.(staff(ctx), ~S|cms.hub_ledger.entry.read{ color = "red" }|)
      |> assert_error_code("unknown_key")
      |> then(&assert(%{"errors" => [%{"fields" => ["color"]}]} = &1))

      say.(staff(ctx), ~s|cms.hub_ledger.entry.read{ site = "#{ctx.other.id}" }|)
      |> assert_error_code("site")
      |> then(&assert(&1["errors"] |> hd() |> Map.fetch!("fields") == ["site"]))

      {:ok, _rule} =
        Rules.add(ctx.admin, ctx.site.id, %{tool: "hub_ledger:entry:touch", cap: :person})

      say.(staff(ctx), ~S|hub.call("hub_ledger:entry:touch", { id = "x" })|)
      |> assert_error_code("person")

      say.(staff(ctx), ~S|cms.hub_ledger.entry.create{ input = { status = "draft" } }|)
      |> assert_error_code("required")
      |> then(&assert(%{"class" => "invalid", "errors" => [%{"fields" => ["title"]}]} = &1))
    end

    test "a script branches on the code and the key of the door's own refusal", ctx do
      assert %{"result" => "limit is too big, ask for 20"} =
               lua_eval(staff(ctx), ~S"""
               local _, err = cms.hub_ledger.entry.read{ limit = 500 }
               local first = err.errors[1]
               if first.code == "out_of_range" and first.fields[1] == "limit" then
                 return "limit is too big, ask for 20"
               end
               return first.code
               """)
    end

    test "assert(...) raises a refusal, so the script fails there", ctx do
      assert %{"errors" => [%{"code" => "script"}], "calls" => [%{"status" => "refused"}]} =
               lua_eval(staff(ctx), ~S|return assert(hub.call("hub_ledger:nope:read", {}))|)
    end
  end

  describe "a name that is not under cms" do
    test "a closed tool and one that is nowhere end the script with a direct call's sentence",
         ctx do
      reads = staff(ctx, read_only: true)
      direct = refused(reads, @create)

      for name <- ~w(cms.hub_ledger.entry.create cms.hub_ledger.entry.creat) do
        assert stopped(reads, "return #{name}{ input = { title = 'x' } }") ==
                 "The script failed at #{name}. #{direct}"
      end

      assert %{"status" => "ok"} =
               lua_eval(
                 staff(ctx),
                 "return cms.hub_ledger.entry.create{ input = { title = 'x' } }"
               )
    end

    test "it is named as the script wrote it: a namespace, a local, brackets, over lines", ctx do
      for {code, name} <- [
            {"cms.nowhere.entry.read{}", "cms.nowhere.entry.read"},
            {~S|cms["hub_ledger"].entry["creat"]{}|, "cms.hub_ledger.entry.creat"},
            {"cms.hub_ledger.entry:creat{}", "cms.hub_ledger.entry.creat"},
            {"local e = cms.hub_ledger.entry\ne.read{}\nreturn e.creat{}", "e.creat"},
            {"local make = cms.hub_ledger.entry.creat\nreturn make{}", "make"},
            {"local old = cms.nowhere\nreturn old.read{}", "old.read"},
            {"local e = cms.hub_ledger.entry\nlocal function go() return e.creat{} end\nreturn go()",
             "e.creat"},
            {"return cms.hub_ledger\n  .entry\n  .creat({\n  })", "cms.hub_ledger.entry.creat"}
          ] do
        assert String.starts_with?(
                 stopped(staff(ctx), code),
                 "The script failed at #{name}. No tool of this name"
               ),
               code
      end
    end

    test "another nil the script calls or reads keeps the words of the language", ctx do
      for code <- [
            "local mine = {}\nreturn mine.creat{}",
            "return nothing()",
            "local cms = { entry = {} }\nreturn cms.entry.creat{}",
            "local e = cms.hub_ledger.entry\ne = {}\nreturn e.creat{}",
            "if cms.hub_ledger.entry.creat then return 1 end\nlocal entry = {}\nreturn entry.creat{}",
            "local r = cms.hub_ledger.entry.read{}\nreturn r.nope.title"
          ] do
        said = stopped(staff(ctx), code)
        assert said =~ "nil value", code
        refute said =~ "No tool of this name", code
      end
    end

    test "a script still asks whether a tool is there, walks the tree and catches the error",
         ctx do
      assert %{"status" => "ok", "result" => result, "calls" => []} =
               lua_eval(staff(ctx, read_only: true), ~S"""
               local entry = cms.hub_ledger.entry
               local found = {}
               for name, call in pairs(entry) do found[#found + 1] = name .. " " .. type(call) end
               table.sort(found)
               local ran, said = pcall(function() return entry.create{} end)
               return {
                 asked = entry.create == nil and cms.nowhere == nil,
                 there = entry.read ~= nil,
                 plain = getmetatable(entry) == nil,
                 found = found,
                 ran = ran,
                 said = type(said)
               }
               """)

      assert %{"asked" => true, "there" => true, "plain" => true, "ran" => false} = result
      assert result["said"] == "string"
      assert "read function" in result["found"]
      refute Enum.any?(result["found"], &(&1 =~ "create"))
    end

    test "the calls before it are told, and it is logged as a failed script, no call of its own",
         ctx do
      answer =
        lua_eval(staff(ctx), ~S"""
        cms.hub_ledger.entry.read{}
        return cms.hub_ledger.entry.creat{}
        """)

      assert %{"errors" => [%{"code" => "script"}], "calls" => [%{"tool" => @read}]} = answer
      assert [%{outcome: :failed}] = rows(ctx, "lua_eval")
      assert [_one_read] = rows(ctx, @read)
    end

    test "a tool that asks a person first is told with the call that reaches it", ctx do
      {:ok, _} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@create), :ask)
      Docs.forget()

      said = stopped(staff(ctx), "return cms.hub_ledger.entry.create{ input = { title = 'x' } }")
      assert said =~ ~s|hub.call("#{@create}", { … })|
      refute said =~ "No tool of this name"

      reads = stopped(staff(ctx, read_only: true), "return cms.hub_ledger.entry.create{}")
      assert reads =~ "No tool of this name"
    end
  end

  describe "a master's site" do
    test "a master names another site per call; the namespace reads that site", ctx do
      answer =
        lua_eval(master(ctx), ~s"""
        local here = assert(cms.hub_ledger.entry.read{ fields = { "title" } })
        local there = assert(cms.hub_ledger.entry.read{ fields = { "title" }, site = "#{ctx.other.id}" })
        return { here = here.records[1].title, there = there.records[1].title }
        """)

      assert %{"status" => "ok", "result" => %{"here" => "Mine", "there" => "Theirs"}} = answer
    end

    test "a site admin reads only its own site's records", ctx do
      assert %{"result" => ["Mine"]} =
               lua_eval(staff(ctx), ~S"""
               local titles = {}
               for _, record in ipairs(cms.hub_ledger.entry.read{}.records) do titles[#titles + 1] = record.title end
               return titles
               """)
    end
  end

  describe "the limits with two thousand tools loaded" do
    setup do
      :ok = plug_in("hub:tools", HubManyTools)
      Docs.forget()
      :ok
    end

    test "every tool has its namespace; time, memory and nesting still stop a script", ctx do
      {:ok, _} = Settings.put("automation.scripts.max_ms", 1_000, site_id: ctx.site.id)

      assert %{"status" => "ok", "result" => 2_000} =
               lua_eval(staff(ctx), ~S"""
               local n = 0
               for _ in pairs(cms.hub_many.entry) do n = n + 1 end
               return n
               """)

      assert %{"errors" => [%{"code" => "time"}]} =
               lua_eval(staff(ctx), "while true do end")

      assert %{"errors" => [%{"code" => "memory"}]} =
               lua_eval(staff(ctx), "return string.rep('x', 64 * 1024 * 1024)")

      assert %{"errors" => [%{"code" => "script"}]} =
               lua_eval(staff(ctx), ~S"""
               local function deeper(n) return 1 + deeper(n + 1) end
               return deeper(1)
               """)
    end
  end

  # The sentence a script that failed ends with.
  defp stopped(caller, code) do
    assert %{"errors" => [%{"code" => "script", "message" => said}]} = lua_eval(caller, code)
    said
  end

  # The sentence a direct call of `tool` is refused with.
  defp refused(caller, tool),
    do:
      lua_eval(caller, "local _, err = hub.call('#{tool}', {})\nreturn err.errors[1].message")[
        "result"
      ]

  defp find(entries, name), do: Enum.find(entries, &(&1["name"] == name))
end
