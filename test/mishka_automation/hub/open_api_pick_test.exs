# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.OpenApiPickTest do
  @moduledoc """
  Picking the tools of an API with a long description (ADR 0083): none is a tool until a person
  picks it (`MishkaAutomation.HubServer :pick`), the window lists every operation a page at a time
  (`MishkaAutomation.HubOperationRow`), and what the description no longer lists waits for it to
  come back.
  """
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.Hub.{Catalog, Servers}
  alias MishkaAutomation.{HubOperationRow, HubServer}
  alias MishkaAutomation.Test.{Engine, HubLua, OutsideApi}
  alias MishkaCmsCore.Install.Extensions

  @three ["thing7", "thing70", "thing700"]

  setup :automation_site

  setup ctx do
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    %{api: OutsideApi.start!()}
  end

  defp added!(ctx, paths) do
    OutsideApi.set!(ctx.api, :description, OutsideApi.description(paths))

    server =
      HubServer
      |> Ash.Changeset.for_create(:add, OutsideApi.attrs(ctx.api), opts(ctx))
      |> Ash.create!()

    Engine.drain()
    row(server)
  end

  defp row(server), do: Ash.get!(HubServer, server.id, authorize?: false, tenant: server.site_id)

  defp pick(server, input, options),
    do: server |> Ash.Changeset.for_update(:pick, input, options) |> Ash.update()

  defp picked!(server, ctx, input) do
    {:ok, _picked} = pick(server, input, opts(ctx))
    Engine.drain()
    row(server)
  end

  defp described!(server, ctx, paths) do
    OutsideApi.set!(ctx.api, :description, OutsideApi.description(paths))
    server |> Ash.Changeset.for_update(:refresh, %{}, opts(ctx)) |> Ash.update!()
  end

  defp operations(server, options, asked \\ %{}, page \\ [limit: 100]) do
    HubOperationRow
    |> Ash.Query.for_read(:read, Map.put(asked, :server, server.id), options)
    |> Ash.read!(page: page)
  end

  defp names(rows), do: Enum.map(rows, & &1.name)
  defp tools(server), do: server.tools |> Enum.map(& &1["name"]) |> Enum.sort()
  defp said(%{errors: errors}), do: Enum.map_join(errors, " ", &Exception.message/1)

  describe "picking" do
    test "makes three of 800 the server's tools, on the hub and in the Library", ctx do
      server = added!(ctx, OutsideApi.many(800))
      assert %{tools: [], picked: nil, spec_facts: %{"listed" => 800}} = server
      assert Servers.site_tools(ctx.site.id) == []

      {:ok, picking} = pick(server, %{add: @three}, opts(ctx))
      assert %{health: :reading} = picking
      Engine.drain()

      server = row(server)
      assert %{health: :healthy, last_error: nil} = server
      assert tools(server) == @three

      hub = for name <- @three, do: "outside:shop:" <> name

      assert Servers.site_tools(ctx.site.id) |> Enum.map(& &1.name) |> Enum.sort() == hub

      found =
        ctx.admin
        |> HubLua.caller(ctx.site.id, read_only: false)
        |> Catalog.for("all")
        |> Enum.map(& &1.name)

      assert hub -- found == []
      refute "outside:shop:thing8" in found

      assert server |> picked!(ctx, %{drop: ["thing70"]}) |> tools() == ["thing7", "thing700"]
    end

    test "takes one of a short description out, and keeps the rest", ctx do
      server = added!(ctx, OutsideApi.many(3))
      assert %{picked: nil} = server

      server = picked!(server, ctx, %{drop: ["thing2"]})
      assert tools(server) == ["thing1", "thing3"]
      assert Enum.sort(server.picked) == ["thing1", "thing3"]

      assert %{tools: [], picked: []} = picked!(server, ctx, %{drop: ["thing1", "thing3"]})
    end

    test "is refused with a sentence past 200, and for what is no operation of it", ctx do
      server = added!(ctx, OutsideApi.many(210))
      most = for number <- 1..200, do: "thing#{number}"

      assert {:error, error} = pick(server, %{add: ["thing201" | most]}, opts(ctx))
      assert said(error) =~ "at most 200"
      assert %{picked: nil} = row(server)

      assert %{tools: tools} = server = picked!(server, ctx, %{add: most})
      assert length(tools) == 200
      assert {:error, error} = pick(server, %{add: ["thing201"]}, opts(ctx))
      assert said(error) =~ "at most 200"
      assert {:ok, _one_for_one} = pick(server, %{add: ["thing201"], drop: ["thing1"]}, opts(ctx))

      assert {:error, error} = pick(server, %{add: ["nothing_like_it"]}, opts(ctx))
      assert unmarked(said(error)) =~ "nothing_like_it can't be a tool"
    end

    test "is refused for a paused or a removed server, and for an MCP server", ctx do
      server = added!(ctx, OutsideApi.many(60))
      act = &(&1 |> Ash.Changeset.for_update(&2, &3, opts(ctx)) |> Ash.update!())

      paused = act.(server, :pause, %{})
      assert {:error, error} = pick(paused, %{add: ["thing1"]}, opts(ctx))
      assert said(error) =~ "Turn it on first"

      other = paused |> act.(:resume, %{}) |> act.(:edit, %{kind: "mcp"})
      assert {:error, _not_an_api} = pick(other, %{add: ["thing1"]}, opts(ctx))

      removed = act.(other, :remove, %{why: "No longer used"})
      assert {:error, _removed} = pick(removed, %{add: ["thing1"]}, opts(ctx))
    end

    test "takes the hub's manage area; a master picks for the server's site", ctx do
      server = added!(ctx, OutsideApi.many(60))

      reader =
        create_user_with_permissions!(["admin:dashboard:automation:hub"], site_id: ctx.site.id)

      assert {:error, %Ash.Error.Forbidden{}} =
               pick(server, %{add: ["thing1"]}, opts(ctx, reader))

      other = automation_site(%{})
      assert {:error, _not_theirs} = pick(server, %{add: ["thing1"]}, opts(other))

      master = create_user_with_permissions!(["*"], [])

      assert {:ok, %{picked: ["thing1"]}} =
               pick(server, %{add: ["thing1"]}, actor: master, tenant: ctx.site.id)
    end
  end

  describe "a picked operation that left the description" do
    test "is no tool, stays among the picks, and is a tool again when it is back", ctx do
      server = ctx |> added!(OutsideApi.many(60)) |> picked!(ctx, %{add: ["thing1", "thing60"]})
      assert tools(server) == ["thing1", "thing60"]

      server = described!(server, ctx, OutsideApi.many(59))
      assert tools(server) == ["thing1"]

      assert %{results: [%{name: "thing60", state: :gone, picked: true, place: 0} | _listed]} =
               operations(server, opts(ctx))

      assert ["thing1", "thing60"] ==
               server
               |> operations(opts(ctx), %{state: :tool})
               |> Map.fetch!(:results)
               |> names()
               |> Enum.sort()

      server = described!(server, ctx, OutsideApi.many(60))
      assert tools(server) == ["thing1", "thing60"]

      server =
        server |> described!(ctx, OutsideApi.many(59)) |> picked!(ctx, %{drop: ["thing60"]})

      assert server.picked == ["thing1"]
    end
  end

  describe "the rows" do
    test "are twenty a page, found by a word, a tag and whether they are tools", ctx do
      server = ctx |> added!(OutsideApi.many(60)) |> picked!(ctx, %{add: ["thing7"]})
      ask = &(server |> operations(opts(ctx), &1) |> Map.fetch!(:results) |> names())

      assert %{results: rows, more?: true} = operations(server, opts(ctx), %{}, limit: 20)

      assert length(rows) == 20

      assert ["thing17", "thing7"] =
               (ask.(%{q: "THING 7"}) ++ ask.(%{q: "/things/17"})) |> Enum.sort()

      assert ask.(%{state: :tool}) == ["thing7"]
      assert length(ask.(%{state: :free})) == 59
      assert length(ask.(%{tag: "Shelf 1"})) == 20
      assert ask.(%{tag: "Shelf 1", state: :tool}) == ["thing7"]

      assert ["Shelf 0", "Shelf 1", "Shelf 2"] =
               HubOperationRow
               |> Ash.Query.for_read(:tags, %{server: server.id}, opts(ctx))
               |> Ash.read!()
               |> Enum.map(& &1.tag)
    end

    test "say why one cannot be a tool, by a row of its own", ctx do
      paths = %{
        "/a" => %{"get" => %{"operationId" => "read-it", "summary" => "Reads it"}},
        "/b" => %{"get" => %{"operationId" => "read_it", "summary" => "Reads it too"}},
        "/c" => %{"get" => %{"operationId" => "old", "deprecated" => true}}
      }

      rows = ctx |> added!(paths) |> operations(opts(ctx)) |> Map.fetch!(:results)
      assert ["old", "same_name"] = rows |> Enum.map(& &1.why) |> Enum.filter(& &1) |> Enum.sort()
      assert [%{picked: true, state: :tool}] = Enum.reject(rows, & &1.why)
      assert Enum.all?(rows, &(&1.why == nil or &1.picked == false))
      assert rows == Enum.uniq_by(rows, & &1.id)
    end

    test "are read with one query, as the reader: another site's are none", ctx do
      server = added!(ctx, OutsideApi.many(60))
      {_rows, asked} = queries(fn -> operations(server, opts(ctx)) end)
      assert Enum.count(asked, &(&1 == "mishka_automation_hub_servers")) == 1

      other = automation_site(%{})
      assert %{results: []} = operations(server, opts(other))
      assert %{results: []} = operations(server, opts(ctx, nobody(ctx)))

      master = create_user_with_permissions!(["*"], [])
      assert %{results: [_one | _more]} = operations(server, actor: master)
      assert %{results: []} = operations(%{id: nil}, opts(ctx))
    end
  end

  defp nobody(ctx),
    do: create_user_with_permissions!(["admin:dashboard:blog"], site_id: ctx.site.id)
end
