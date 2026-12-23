# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.IncludeTest do
  @moduledoc """
  A read answers its related records with `include`, as JSON:API's `include` does (#225 stage 3):
  only the paths the resource offers the caller, one query a path, at most the related records
  the options allow, the caller's own site only, and no sensitive field of a related record. A
  path it does not take is refused by name, with the paths it takes, and nothing runs.
  """
  # The test's tools are plugins on global events, the built catalogue is the node's, and two
  # tests change the include options.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Hub.{Catalog, Include, Tool}
  alias MishkaAutomation.Hub.Protocol.Full
  alias MishkaAutomation.Test.Hooks.HubLedgerActions
  alias MishkaAutomation.Test.HubLedger.{Book, Entry, Shelf}
  alias MishkaCmsCore.Agent.Actions

  @moduletag :capture_log
  @book "hub_ledger:book:read"

  setup do
    :ok = plug_in(Actions.event(), HubLedgerActions)
    people = people!(["admin:dashboard:automation:*"])
    book = Ash.Seed.seed!(Book, %{name: "Ledger"})

    for {site, title} <- [
          {people.site, "Ours"},
          {people.site, "Also ours"},
          {people.other, "Theirs"}
        ],
        do:
          Ash.Seed.seed!(Entry, %{
            site_id: site.id,
            book_id: book.id,
            title: title,
            secret: "never-" <> title
          })

    Map.put(people, :book, book)
  end

  defp hub(user, site), do: caller(user, site.id, group: "dev", read_only: false)

  # The test's own book: the ledger's records are the node's, kept across tests.
  defp mine(ctx, args), do: Map.put(args, "filter", %{"id" => %{"eq" => ctx.book.id}})

  defp tool(caller, name), do: Enum.find(Catalog.for(caller, "dev"), &(&1.name == name))

  describe "a read with include" do
    test "answers each record's related records of the call's site, with no sensitive field",
         ctx do
      assert %{"records" => [book]} =
               ctx.master
               |> hub(ctx.site)
               |> call_tool(@book, mine(ctx, %{"include" => ["entries"]}))
               |> assert_allowed()

      assert book["name"] == "Ledger"
      assert book["entries"] |> Enum.map(& &1["title"]) |> Enum.sort() == ["Also ours", "Ours"]
      refute Enum.any?(book["entries"], &Map.has_key?(&1, "secret"))
      refute JSON.encode!(book) =~ "never-"
    end

    test "answers nothing related unasked", ctx do
      assert %{"records" => [book]} =
               ctx.master |> hub(ctx.site) |> call_tool(@book, mine(ctx, %{})) |> assert_allowed()

      refute Map.has_key?(book, "entries")
    end

    test "loads at most the related records the options allow", ctx do
      put_include(related: 1)

      assert %{"records" => [%{"entries" => [_one]}]} =
               ctx.master
               |> hub(ctx.site)
               |> call_tool(@book, mine(ctx, %{"include" => ["entries"]}))
               |> assert_allowed()
    end

    test "refuses a path it does not take by name, with the ones it takes", ctx do
      assert {:refused, {:invalid, sentence, table}} =
               ctx.master
               |> hub(ctx.site)
               |> call_tool(@book, %{"include" => ["entries", "owner"]})

      assert sentence =~ "owner"
      assert sentence =~ "It includes entries."
      refute sentence =~ "master_entries"
      assert [%{"code" => "unknown_include", "fields" => ["include"]}] = table["errors"]
    end

    test "refuses more paths than the options allow", ctx do
      put_include(paths: 0)

      assert {:refused, {:invalid, _sentence, table}} =
               ctx.master
               |> hub(ctx.site)
               |> call_tool(@book, mine(ctx, %{"include" => ["entries"]}))

      assert [%{"code" => "too_long", "fields" => ["include"]}] = table["errors"]
    end

    test "goes on from a relationship of a resource with no JSON:API, by the same rule", ctx do
      args = %{"include" => ["entries.book"], "fields" => %{"entry" => ["title"]}}

      assert %{"records" => [%{"entries" => [entry | _more]}]} =
               ctx.master
               |> hub(ctx.site)
               |> call_tool(@book, mine(ctx, args))
               |> assert_allowed()

      assert %{"book" => %{"name" => "Ledger"}} = entry
      refute Map.has_key?(entry, "status")

      for {wrong, near} <- [
            {"entries.owner", "entries.book, entries.parent"},
            {"entries.book.entries", "entries.book, entries.parent"},
            {"owner.book", "It includes entries."}
          ] do
        assert {:refused, {:invalid, sentence, _table}} =
                 ctx.master |> hub(ctx.site) |> call_tool(@book, %{"include" => [wrong]})

        assert sentence =~ near, wrong
      end
    end

    test "a record of another site never comes back, through a master's relationship either",
         ctx do
      {{:ok, answer, _raw}, []} =
        Include.into({:ok, [%{"id" => ctx.book.id}], [ctx.book]}, Book, [[:master_entries]], %{
          actor: ctx.master,
          site_id: ctx.site.id
        })

      assert [%{"master_entries" => entries}] = answer
      assert entries |> Enum.map(& &1["title"]) |> Enum.sort() == ["Also ours", "Ours"]
    end
  end

  describe "a relationship with a rule of its own" do
    setup ctx do
      above = Ash.Seed.seed!(Shelf, %{site_id: ctx.site.id, name: "Above", book_id: ctx.book.id})
      shelf = Ash.Seed.seed!(Shelf, %{site_id: ctx.site.id, name: "Below", above_id: above.id})
      %{above: above, shelf: shelf}
    end

    test "one whose read answers only pages answers its first page, and says when it goes on",
         ctx do
      read = fn ->
        Include.into({:ok, [%{}], [ctx.above]}, Shelf, [[:paged_entries]], %{
          actor: ctx.admin,
          tenant: ctx.site.id,
          site_id: ctx.site.id
        })
      end

      assert {{:ok, [%{"paged_entries" => entries}], _raw}, []} = read.()
      assert entries |> Enum.map(& &1["title"]) |> Enum.sort() == ["Also ours", "Ours"]

      put_include(related: 1)
      assert {{:ok, [%{"paged_entries" => [_one]}], _raw}, ["paged_entries"]} = read.()
    end

    test "a master's goes on from a record of one site", ctx do
      {{:ok, [%{"above" => above}], _raw}, []} =
        Include.into({:ok, [%{}], [ctx.shelf]}, Shelf, [[:above, :master_entries]], %{
          actor: ctx.master,
          site_id: ctx.site.id,
          fields: %{Shelf => [:name]}
        })

      assert %{"name" => "Above"} = above

      assert above["master_entries"] |> Enum.map(& &1["title"]) |> Enum.sort() ==
               ["Also ours", "Ours"]
    end

    test "a count of a master's is offered to a master's twin only" do
      assert :entries_count in Tool.resource_fields(Shelf, :tenant)
      refute :master_entries_count in Tool.resource_fields(Shelf, :tenant)
      assert :master_entries_count in Tool.resource_fields(Shelf, :twin)
    end
  end

  describe "the paths a caller is offered" do
    test "a site call never takes a master_ relationship, a master's twin only takes it" do
      tool = %Tool{name: "hub_ledger:book:read", resource: Book, action: :read}

      assert Tool.include_paths(tool, :tenant) == [[:entries]]
      assert Tool.include_paths(tool, :twin) == [[:master_entries]]
      assert Tool.include_paths(tool, :twin) |> List.flatten() |> Enum.all?(&(&1 != :entries))
    end

    test "describe_tool names the paths, a removal takes none", ctx do
      caller = hub(ctx.master, ctx.site)

      assert %{
               "properties" => %{
                 "include" => %{"items" => %{"anyOf" => [%{"enum" => ["entries"]}, _on]}}
               }
             } =
               caller |> tool(@book) |> Tool.schema()

      [destroy] = for %{name: "hub_ledger:entry:destroy"} = tool <- Catalog.tools(), do: tool
      refute destroy |> Tool.schema() |> get_in(["properties", "include"])
    end

    test "a list of tools names the related types with no list of their fields", ctx do
      caller = caller(ctx.master, ctx.site.id, group: "all", read_only: false)
      tools = Catalog.for(caller, "all")

      size = fn property ->
        tools
        |> Full.definitions()
        |> Enum.map(&get_in(&1, ["inputSchema", "properties", property]))
        |> Enum.reject(&is_nil/1)
        |> Full.tokens()
      end

      whole = tools |> Full.definitions(&Tool.schema/1) |> Full.tokens()
      listed = tools |> Full.definitions() |> Full.tokens()

      assert listed < whole
      assert size.("include") * 10 < listed

      for %{"inputSchema" => %{"properties" => %{"fields" => %{"properties" => types}}}} <-
            Full.definitions(tools),
          {_type, names} <- types,
          do: assert(names == %{"type" => "array"})

      assert %{
               "properties" => %{
                 "fields" => %{"properties" => %{"entry" => %{"items" => %{"enum" => names}}}}
               }
             } =
               caller(ctx.master, ctx.site.id, group: "dev") |> tool(@book) |> Tool.schema()

      assert "title" in names
    end

    test "no path is deeper than the options allow" do
      put_include(depth: 0)
      assert Tool.include_paths(%Tool{name: "x:y", resource: Book, action: :read}, :tenant) == []
    end
  end

  describe "a read of the database with include" do
    setup ctx do
      connection =
        [actor: ctx.admin, tenant: ctx.site.id]
        |> Generator.connection()
        |> Generator.generate()

      %{connection: connection}
    end

    test "costs one query a path, and a related person holds no password", ctx do
      caller = caller(ctx.admin, ctx.site.id, group: "all", read_only: false)

      read = fn args ->
        caller |> call_tool("automation:connection:read", args) |> assert_allowed()
      end

      read.(%{})
      {plain, _answer} = counted(fn -> read.(%{}) end)
      {owner, answer} = counted(fn -> read.(%{"include" => ["owner"]}) end)
      {both, _answer} = counted(fn -> read.(%{"include" => ["owner", "calls"]}) end)

      assert owner - plain == 1
      assert both - plain == 2

      assert %{"records" => [%{"owner" => %{"id" => owner_id} = person}]} = answer
      assert owner_id == ctx.admin.id
      refute Map.has_key?(person, "hashed_password")
    end

    test "costs the same queries for one record and for fifty", ctx do
      caller = caller(ctx.admin, ctx.site.id, group: "all", read_only: false)

      read = fn limit ->
        caller
        |> call_tool("automation:connection:read", %{
          "include" => ["owner", "calls"],
          "limit" => limit
        })
        |> assert_allowed()
      end

      [actor: ctx.admin, tenant: ctx.site.id]
      |> Generator.connection()
      |> Generator.generate_many(49)

      read.(1)
      {one, %{"records" => [_one]}} = counted(fn -> read.(1) end)
      {fifty, %{"records" => records}} = counted(fn -> read.(50) end)

      assert length(records) == 50
      assert Enum.all?(records, &(&1["owner"]["id"] == ctx.admin.id and &1["calls"] == []))
      assert fifty == one
    end
  end

  defp put_include(given) do
    before = Application.get_env(:mishka_automation, :hub_include)
    Application.put_env(:mishka_automation, :hub_include, given)

    on_exit(fn ->
      case before do
        nil -> Application.delete_env(:mishka_automation, :hub_include)
        kept -> Application.put_env(:mishka_automation, :hub_include, kept)
      end
    end)
  end

  # The queries `fun` sends, in this process or a task it started (Ash loads two relationships at
  # once), and what it answered. A query of another test is not counted.
  defp counted(fun) do
    test = self()
    handler = "include-test-#{System.unique_integer([:positive])}"

    event =
      Application.fetch_env!(:mishka_cms_core, :repo).config()[:telemetry_prefix] ++ [:query]

    :ok =
      :telemetry.attach(
        handler,
        event,
        fn _event, _measurements, _metadata, _config ->
          if self() == test or test in Process.get(:"$callers", []),
            do: send(test, :related_query)
        end,
        nil
      )

    answer = fun.()
    :telemetry.detach(handler)
    {sent(0), answer}
  end

  defp sent(count) do
    receive do
      :related_query -> sent(count + 1)
    after
      0 -> count
    end
  end
end
