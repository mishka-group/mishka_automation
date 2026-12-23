# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.FieldsTest do
  @moduledoc """
  A read tool answers only the fields a call names in `fields`, and the id (#196): its query
  selects no other column, a calculation is answered only when named, a field its policies forbid
  is left out, a name it does not take is refused by name, with the names it takes, and runs
  nothing, and a tool that does
  not read takes no `fields`.
  """
  # The test's tools are plugins on global events, and the built catalogue is the node's.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase

  require Ash.Query

  alias MishkaAutomation.Hub.{Catalog, Error, Tool}
  alias MishkaAutomation.HubCall
  alias MishkaAutomation.Test.Hooks.{HubLedgerActions, HubOperations, HubTools}
  alias MishkaAutomation.Test.HubLedger.Entry
  alias MishkaCmsCore.Agent.{Actions, Operation}

  @moduletag :capture_log
  @read "hub_ledger:entry:read"

  setup do
    :ok = plug_in(Actions.event(), HubLedgerActions)
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = plug_in("hub:tools", HubTools)
    people = people!(["admin:dashboard:automation:*"])

    entry =
      Ash.Seed.seed!(Entry, %{
        site_id: people.site.id,
        title: "Kept",
        status: "draft",
        note: "for masters"
      })

    Map.put(people, :entry, entry)
  end

  defp hub(user, site), do: caller(user, site.id, group: "dev", read_only: false)

  test "a read answers the named fields and the id; a forbidden field is left out", ctx do
    args = %{"fields" => ["title", "note"]}

    assert %{"records" => [record]} =
             ctx.admin |> hub(ctx.site) |> call_tool(@read, args) |> assert_allowed()

    assert record == %{"id" => ctx.entry.id, "title" => "Kept"}

    assert %{"records" => [record]} =
             ctx.master |> hub(ctx.site) |> call_tool(@read, args) |> assert_allowed()

    assert record == %{"id" => ctx.entry.id, "title" => "Kept", "note" => "for masters"}

    assert %{"records" => [whole]} =
             ctx.admin |> hub(ctx.site) |> call_tool(@read, %{}) |> assert_allowed()

    assert %{"status" => "draft", "site_id" => _} = whole
    refute Map.has_key?(whole, "note")
  end

  test "a named calculation is answered to who may read it, and never unasked", ctx do
    args = %{"fields" => ["title", "loud_title"]}

    assert %{"records" => [record]} =
             ctx.master |> hub(ctx.site) |> call_tool(@read, args) |> assert_allowed()

    assert record == %{"id" => ctx.entry.id, "title" => "Kept", "loud_title" => "Kept!"}

    assert %{"records" => [record]} =
             ctx.admin |> hub(ctx.site) |> call_tool(@read, args) |> assert_allowed()

    assert record == %{"id" => ctx.entry.id, "title" => "Kept"}

    assert %{"records" => [whole]} =
             ctx.master |> hub(ctx.site) |> call_tool(@read, %{}) |> assert_allowed()

    refute Map.has_key?(whole, "loud_title")
  end

  test "a read whose calculation fails says what failed, and its row keeps the reason", ctx do
    for user <- [ctx.master, ctx.admin] do
      assert {:failed, text} =
               user |> hub(ctx.site) |> call_tool(@read, %{"fields" => ["title", "broken"]})

      assert %{"errors" => [%{"code" => "unknown", "message" => message}]} =
               Error.of({:failed, text})

      assert message =~ "failed with an error in its own code"
      assert message =~ ~r/by the id [0-9a-f-]{36}/
      refute message =~ "s3cr3t"
    end

    rows =
      HubCall
      |> Ash.Query.filter(tool == ^@read)
      |> Ash.read!(authorize?: false, tenant: ctx.site.id)

    assert [_master, _admin] = rows

    for row <- rows do
      assert %HubCall{outcome: :failed, reason: "unknown"} = row
      assert HubCall.refusal(row) =~ "failed with an error in its own code"
      refute inspect(row) =~ "s3cr3t"
      refute inspect(row) =~ "ArgumentError"
    end
  end

  test "the query selects only the named columns and the id", ctx do
    caller = caller(ctx.admin, ctx.site.id, group: "all", read_only: false)
    create_project!([name: "Selected"], actor: ctx.admin, tenant: ctx.site.id)
    me = self()
    handler = "fields-test-#{inspect(me)}"

    :ok =
      :telemetry.attach(
        handler,
        Application.fetch_env!(:mishka_cms_core, :repo).config()[:telemetry_prefix] ++ [:query],
        fn _event, _measurements, %{source: source, query: query}, _config ->
          if source == "mishka_automation_projects", do: send(me, {:selected, query})
        end,
        nil
      )

    on_exit(fn -> :telemetry.detach(handler) end)

    assert %{"records" => [%{"name" => "Selected"} = record]} =
             caller
             |> call_tool("hub_test:project:read", %{"fields" => ["name"]})
             |> assert_allowed()

    assert record |> Map.keys() |> Enum.sort() == ["id", "name"]
    assert_receive {:selected, sql}
    refute sql =~ "description"
    refute sql =~ "inserted_at"
  end

  test "a name the read does not take is refused by name, with the names it takes, and nothing runs",
       ctx do
    caller = hub(ctx.admin, ctx.site)
    [read] = for %{name: @read} = tool <- Catalog.for(caller, "dev"), do: tool

    assert {:refused, {:invalid, sentence, _table}} =
             call_tool(caller, @read, %{"fields" => ["title", "password"]})

    [refused, taken] = String.split(sentence, " It answers ")
    assert refused =~ "password"
    refute refused =~ "title"

    assert taken |> String.trim_trailing(".") |> String.split(", ") ==
             Enum.map(Tool.field_names(read), &Atom.to_string/1)

    assert {:refused, {:invalid, _sentence, _table}} =
             ctx.admin |> hub(ctx.site) |> call_tool(@read, %{"fields" => "title"})
  end

  test "describe_tool offers fields on a read and a change with their names, and a removal takes none",
       ctx do
    caller = hub(ctx.admin, ctx.site)
    [read] = for %{name: @read} = tool <- Catalog.for(caller, "dev"), do: tool

    assert %{"properties" => %{"fields" => %{"items" => %{"enum" => names}}}} = Tool.schema(read)
    assert "title" in names and "note" in names and "loud_title" in names

    [create] = for %{name: "hub_ledger:entry:create"} = tool <- Catalog.tools(), do: tool
    assert %{"items" => %{"enum" => ^names}} = Tool.schema(create)["properties"]["fields"]

    [destroy] = for %{name: "hub_ledger:entry:destroy"} = tool <- Catalog.tools(), do: tool
    refute Map.has_key?(Tool.schema(destroy)["properties"], "fields")

    assert {:unknown, ["fields"], _sent} =
             Tool.arranged(destroy, %{"id" => ctx.entry.id, "fields" => ["title"]})
  end

  describe "a change's answer" do
    test "holds only the fields the call named, and the id", ctx do
      answer =
        ctx.admin
        |> hub(ctx.site)
        |> call_tool("hub_ledger:entry:create", %{
          "input" => %{"title" => "Made", "secret" => "kept-back"},
          "fields" => ["title"]
        })
        |> assert_allowed()

      assert %{"id" => _id, "title" => "Made"} = answer
      assert answer |> Map.drop(["made"]) |> Map.keys() |> Enum.sort() == ["id", "title"]
    end

    test "holds the related records the call included", ctx do
      book = Ash.Seed.seed!(MishkaAutomation.Test.HubLedger.Book, %{name: "Kept book"})
      Ash.Seed.update!(ctx.entry, %{book_id: book.id})

      answer =
        ctx.admin
        |> hub(ctx.site)
        |> call_tool("hub_ledger:entry:update", %{
          "id" => ctx.entry.id,
          "input" => %{"title" => "Changed"},
          "include" => ["book"],
          "fields" => %{"entry" => ["title"], "book" => ["name"]}
        })
        |> assert_allowed()

      assert %{"title" => "Changed", "book" => %{"id" => book_id, "name" => "Kept book"}} = answer
      assert book_id == book.id
      refute Map.has_key?(answer, "status")
    end
  end

  describe "fields by type" do
    setup ctx do
      book = Ash.Seed.seed!(MishkaAutomation.Test.HubLedger.Book, %{name: "Typed"})
      Ash.Seed.update!(ctx.entry, %{book_id: book.id})
      %{book: book}
    end

    test "names the fields of the tool's own records and of the related ones", ctx do
      assert %{"records" => [entry]} =
               ctx.admin
               |> hub(ctx.site)
               |> call_tool(@read, %{
                 "include" => ["book"],
                 "fields" => %{"entry" => ["status"], "book" => ["name"]}
               })
               |> assert_allowed()

      assert entry == %{
               "id" => ctx.entry.id,
               "status" => "draft",
               "book" => %{"id" => ctx.book.id, "name" => "Typed"}
             }
    end

    test "names the fields of a related record of the tool's own type too", ctx do
      child =
        Ash.Seed.seed!(Entry, %{site_id: ctx.site.id, title: "Child", parent_id: ctx.entry.id})

      args = %{"include" => ["parent"], "filter" => %{"title" => %{"eq" => "Child"}}}
      call = &(ctx.admin |> hub(ctx.site) |> call_tool(@read, &1) |> assert_allowed())

      assert %{"records" => [entry]} =
               call.(Map.put(args, "fields", %{"entry" => ["title"]}))

      assert entry == %{
               "id" => child.id,
               "title" => "Child",
               "parent" => %{"id" => ctx.entry.id, "title" => "Kept"}
             }

      assert %{"records" => [%{"parent" => %{"status" => "draft"}}]} = call.(args)
    end

    test "refuses a type it does not answer, with the types it does", ctx do
      assert {:refused, {:invalid, sentence, table}} =
               ctx.admin
               |> hub(ctx.site)
               |> call_tool(@read, %{"include" => ["book"], "fields" => %{"tag" => ["name"]}})

      assert sentence =~ "tag"
      assert sentence =~ "book, entry"
      assert [%{"code" => "unknown_field"}] = table["errors"]

      assert {:refused, {:invalid, _sentence, _table}} =
               ctx.admin
               |> hub(ctx.site)
               |> call_tool(@read, %{"fields" => %{"entry" => ["secret"]}})
    end
  end

  describe "a calculation with arguments" do
    @inputs %{"entry" => %{"titled" => %{"prefix" => ">"}}}

    test "is answered with the arguments field_inputs gives it", ctx do
      assert %{"records" => [entry]} =
               ctx.admin
               |> hub(ctx.site)
               |> call_tool(@read, %{"fields" => ["title", "titled"], "field_inputs" => @inputs})
               |> assert_allowed()

      assert entry == %{"id" => ctx.entry.id, "title" => "Kept", "titled" => ">Kept"}
    end

    test "is refused without the argument it needs, or with one it does not take", ctx do
      caller = hub(ctx.admin, ctx.site)

      assert {:refused, {:invalid, sentence, table}} =
               call_tool(caller, @read, %{"fields" => ["titled"]})

      assert sentence =~ "prefix"

      assert [%{"code" => "required", "fields" => ["field_inputs", "entry", "titled", "prefix"]}] =
               table["errors"]

      assert {:refused, {:invalid, _sentence, table}} =
               call_tool(caller, @read, %{
                 "fields" => ["titled"],
                 "field_inputs" => %{"entry" => %{"titled" => %{"prefix" => "a", "loud" => true}}}
               })

      assert [%{"code" => "unknown_field"}] = table["errors"]

      assert {:refused, {:invalid, _sentence, _table}} =
               call_tool(caller, @read, %{
                 "fields" => ["title"],
                 "field_inputs" => %{"entry" => %{"loud_title" => %{}}}
               })
    end

    test "of a related record is answered too", ctx do
      book = Ash.Seed.seed!(MishkaAutomation.Test.HubLedger.Book, %{name: "Argued"})
      Ash.Seed.update!(ctx.entry, %{book_id: book.id})

      assert %{"records" => [%{"entries" => [entry]}]} =
               ctx.master
               |> hub(ctx.site)
               |> call_tool("hub_ledger:book:read", %{
                 "filter" => %{"id" => %{"eq" => book.id}},
                 "include" => ["entries"],
                 "fields" => %{"entry" => ["titled"]},
                 "field_inputs" => @inputs
               })
               |> assert_allowed()

      assert entry == %{"id" => ctx.entry.id, "titled" => ">Kept"}
    end

    test "describe_tool names its arguments under field_inputs", ctx do
      [read] = for %{name: @read} = tool <- Catalog.for(hub(ctx.admin, ctx.site), "dev"), do: tool

      assert %{"entry" => %{"properties" => %{"titled" => %{"required" => ["prefix"]}}}} =
               Tool.schema(read)["properties"]["field_inputs"]["properties"]
    end
  end
end
