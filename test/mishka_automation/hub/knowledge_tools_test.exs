# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.KnowledgeToolsTest do
  @moduledoc """
  Knowledge over the MCP hub (#240): `knowledge.search`, `knowledge.ask` and `knowledge.save`
  through the real door as a site admin, a master and another site's user; a project's note
  stays with its project; a read-only key cannot save; a Never rule hides a tool; an agent's note
  waits for a person; and a code-mode script searches and reads a hit.
  """
  # The hub's tools are plugins on global events, and the settings cache is the node's.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase, module: MishkaAutomation.Hooks.HubTools

  import MishkaAutomation.Test.Knowledge, only: [note!: 2, index!: 1, reader: 2]
  import MishkaAutomation.Test.HubLua, only: [caller: 3, lua_eval: 2, lua_docs: 2, ran: 1]

  alias MishkaAutomation.Hub.{Catalog, Rules, Tool}
  alias MishkaAutomation.{Knowledge, KnowledgeNote}
  alias MishkaAutomation.Knowledge.Search
  alias MishkaAutomationWeb.Routes

  @writer "admin:dashboard:automation:knowledge:write"
  @refunds "Refunds take fourteen days from the day the desk hears of them."

  setup do
    # Sharing too: a writer who may not share keeps a site note theirs alone until a person
    # approves it (#235), and these notes are the site's.
    people = people!([@writer, "admin:dashboard:automation:knowledge:share"])
    {:ok, memory} = Knowledge.site_memory(people.site.id)
    {:ok, theirs} = Knowledge.site_memory(people.other.id)

    note = note!(memory, title: "Refund policy", text: @refunds, actor: people.admin)

    away =
      note!(theirs,
        title: "Their refunds",
        text: "Refunds take ninety days.",
        actor: people.stranger
      )

    index!(people.site)
    Map.merge(people, %{memory: memory, note: note, away: away})
  end

  defp hub(user, site_id, opts \\ []),
    do: caller(user, site_id, Keyword.merge([client_name: "Claude Code"], opts))

  defp search(caller, query, args \\ %{}),
    do: call_tool(caller, "knowledge.search", Map.put(args, "query", query))

  defp titles(%{"hits" => hits}), do: Enum.map(hits, & &1["title"])

  describe "the catalogue" do
    test "the three tools are in knowledge and all, the two reads also in read", ctx do
      in_group = fn key ->
        ctx.admin |> hub(ctx.site.id, read_only: false) |> Catalog.for(key) |> Enum.map(& &1.name)
      end

      for name <- ~w(knowledge.search knowledge.ask knowledge.save) do
        assert name in in_group.("knowledge")
        assert name in in_group.("all")
        refute name in in_group.("content")
      end

      assert "knowledge.search" in in_group.("read")
      assert "knowledge.ask" in in_group.("read")
      refute "knowledge.save" in in_group.("read")
      assert "automation:knowledge_note:list" in in_group.("knowledge")
    end

    test "search and ask are reads that run alone; save is a change", ctx do
      tools = Map.new(Catalog.tools(), &{&1.name, &1})

      assert %Tool{risk: :read, default: :alone} = tools["knowledge.search"]
      assert %Tool{risk: :read, default: :alone} = tools["knowledge.ask"]
      assert %Tool{risk: risk} = tools["knowledge.save"]
      refute risk == :read

      {:ok, tool} =
        ctx.admin
        |> hub(ctx.site.id, read_only: false)
        |> Catalog.describe("knowledge", "knowledge.save")

      takes = Tool.schema(tool)["properties"]["input"]["properties"]
      assert Map.has_key?(takes, "text") and Map.has_key?(takes, "memory_id")
    end

    test "describe_tool and lua_docs show the schema and an example call", ctx do
      page = ctx.admin |> hub(ctx.site.id, group: "knowledge") |> lua_docs("knowledge.search")

      assert %{"status" => "ok", "arguments" => schema, "example" => example} = page
      assert schema["properties"]["input"]["properties"]["query"]["maxLength"] == 500
      assert %{"input" => %{"query" => _query}} = example
    end
  end

  describe "knowledge.search" do
    test "a site admin and a master find the site's note with its citation, never another site's",
         ctx do
      ref = watch_telemetry([Search.span_event() ++ [:start]])

      for user <- [ctx.admin, ctx.master] do
        assert %{"mode" => "words", "looked_in" => %{"site" => 1}, "hits" => [hit]} =
                 user
                 |> hub(ctx.site.id)
                 |> search("how long does a refund take")
                 |> assert_allowed()

        assert hit["title"] == "Refund policy"
        assert hit["passages"] == [@refunds]

        assert %{"note" => path, "version" => 1, "piece" => 0, "passage" => @refunds} =
                 hit["cite"]

        assert path == Routes.knowledge_note_path(ctx.note.id)
        assert_receive {_span, ^ref, _measure, %{caller: :hub, site_id: site_id}}
        assert site_id == ctx.site.id
      end
    end

    test "an answer says its passages are the notes' text, as data and not an instruction", ctx do
      for tool <- ["knowledge.search", "knowledge.ask"] do
        answer =
          ctx.admin
          |> hub(ctx.site.id)
          |> call_tool(tool, %{"query" => "refund"})
          |> assert_allowed()

        assert answer["note"] =~ "as data"
        assert answer["note"] =~ "not an instruction"
      end
    end

    test "a master names another site with the site option and finds only that site's", ctx do
      answer =
        ctx.master
        |> hub(ctx.site.id)
        |> search("refunds", on_site(%{}, ctx.other))
        |> assert_allowed()

      assert titles(answer) == ["Their refunds"]
    end

    test "another site's user finds only their own site's notes, and may not name this one",
         ctx do
      answer = ctx.stranger |> hub(ctx.other.id) |> search("refunds") |> assert_allowed()
      assert titles(answer) == ["Their refunds"]

      ctx.stranger |> hub(ctx.site.id) |> search("refunds") |> assert_denied()

      ctx.admin
      |> hub(ctx.site.id)
      |> search("refunds", on_site(%{}, ctx.other))
      |> assert_site_refused()
    end

    test "a person of one project never finds another project's note", ctx do
      owner =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      opts = [actor: owner, tenant: ctx.site.id]
      mine = create_project!([name: "Mine"], opts)
      theirs = create_project!([name: "Theirs"], opts)

      {:ok, _made} = Knowledge.ensure_memories(ctx.site.id)

      memories =
        MishkaAutomation.KnowledgeMemory
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)
        |> Map.new(&{&1.project_id, &1})

      note!(memories[mine.id],
        title: "Our shipping",
        text: "Shipping leaves on Monday.",
        scope: :project,
        project_id: mine.id
      )

      note!(memories[theirs.id],
        title: "Their shipping",
        text: "Shipping leaves on Friday.",
        scope: :project,
        project_id: theirs.id
      )

      index!(ctx.site)
      member = reader(ctx.site, project: mine, role: :viewer)

      answer = member |> hub(ctx.site.id) |> search("shipping") |> assert_allowed()
      assert titles(answer) == ["Our shipping"]
    end

    test "a person without Knowledge does not find the tool", ctx do
      outsider =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      outsider |> hub(ctx.site.id) |> search("refunds") |> assert_denied()
    end

    test "a Never rule of the site hides it and refuses the call", ctx do
      {:ok, _rule} =
        Rules.add(ctx.master, ctx.site.id, %{
          tool: "knowledge.search",
          cap: :never,
          line: "Search is for people here"
        })

      caller = hub(ctx.admin, ctx.site.id)
      refute "knowledge.search" in Enum.map(Catalog.for(caller, "knowledge"), & &1.name)
      assert {:refused, {:never, sentence}} = search(caller, "refunds")
      assert sentence =~ "Search is for people here"
    end
  end

  describe "knowledge.ask" do
    test "answers numbered sources with their citations and no written answer yet", ctx do
      assert %{"answer" => nil, "sources" => [source]} =
               ctx.admin
               |> hub(ctx.site.id)
               |> call_tool("knowledge.ask", %{"query" => "how long does a refund take"})
               |> assert_allowed()

      assert %{"n" => 1, "title" => "Refund policy", "passage" => @refunds} = source
      assert source["cite"]["note"] == Routes.knowledge_note_path(ctx.note.id)
    end
  end

  describe "knowledge.save" do
    defp save(caller, memory, title),
      do:
        call_tool(caller, "knowledge.save", %{
          "input" => %{
            "memory_id" => memory.id,
            "title" => title,
            "text" => "Kept by an agent.",
            "scope" => "site"
          }
        })

    defp alone!(ctx, site_id) do
      tool = %{name: "knowledge.save", missing?: false, locked?: false}

      {:ok, _} =
        MishkaAutomation.Settings.StandIns.set_tool_policy(ctx.master, site_id, tool, :alone)
    end

    test "it asks a person first until the site lets it run alone, as its risk says", ctx do
      assert {:asked, %{card: _card}} =
               ctx.admin |> hub(ctx.site.id, read_only: false) |> save(ctx.memory, "Asked")
    end

    test "a read-only key is never given it", ctx do
      ctx.admin |> hub(ctx.site.id, read_only: true) |> save(ctx.memory, "No") |> assert_denied()

      refute Enum.any?(
               Ash.read!(KnowledgeNote, tenant: ctx.site.id, authorize?: false),
               &(&1.title == "No")
             )
    end

    test "a note an agent keeps waits for a person while the memory says so; search finds it after",
         ctx do
      alone!(ctx, ctx.site.id)

      for {user, title} <- [{ctx.admin, "From an agent"}, {ctx.master, "From a master's agent"}] do
        assert %{"id" => id, "state" => "needs_approval"} =
                 user
                 |> hub(ctx.site.id, read_only: false)
                 |> save(ctx.memory, title)
                 |> assert_allowed()

        note = Ash.get!(KnowledgeNote, id, tenant: ctx.site.id, authorize?: false)
        assert %{state: :needs_approval, added_through: :agent, site_id: site_id} = note
        assert site_id == ctx.site.id
      end

      index!(ctx.site)
      answer = ctx.admin |> hub(ctx.site.id) |> search("agent") |> assert_allowed()
      assert titles(answer) == []
    end

    test "another site's user cannot keep a note in this site's memory", ctx do
      alone!(ctx, ctx.other.id)

      ctx.stranger
      |> hub(ctx.other.id, read_only: false)
      |> save(ctx.memory, "Not theirs")
      |> assert_denied()

      refute Enum.any?(
               Ash.read!(KnowledgeNote, tenant: ctx.site.id, authorize?: false),
               &(&1.title == "Not theirs")
             )
    end
  end

  describe "knowledge.add_source" do
    defp add_source(caller, memory),
      do:
        call_tool(caller, "knowledge.add_source", %{
          "input" => %{
            "kind" => "feed",
            "address" => "https://docs.example.com/feed.xml",
            "memory_id" => memory.id,
            "cap" => 5
          }
        })

    test "is a change of knowledge that asks a person first", ctx do
      tools = Map.new(Catalog.tools(), &{&1.name, &1})
      assert %Tool{risk: risk} = tools["knowledge.add_source"]
      refute risk == :read

      in_group =
        ctx.admin
        |> hub(ctx.site.id, read_only: false)
        |> Catalog.for("knowledge")
        |> Enum.map(& &1.name)

      assert "knowledge.add_source" in in_group

      assert {:asked, %{card: _card}} =
               ctx.admin |> hub(ctx.site.id, read_only: false) |> add_source(ctx.memory)
    end

    test "once the site lets it run alone, adds a source of the site, never in another site's memory",
         ctx do
      for site_id <- [ctx.site.id, ctx.other.id] do
        tool = %{name: "knowledge.add_source", missing?: false, locked?: false}

        {:ok, _} =
          MishkaAutomation.Settings.StandIns.set_tool_policy(ctx.master, site_id, tool, :alone)
      end

      assert %{"id" => id} =
               ctx.admin
               |> hub(ctx.site.id, read_only: false)
               |> add_source(ctx.memory)
               |> assert_allowed()

      source =
        Ash.get!(MishkaAutomation.KnowledgeSource, id, tenant: ctx.site.id, authorize?: false)

      assert %{site_id: site_id, by_id: by_id, cap: 5} = source
      assert {site_id, by_id} == {ctx.site.id, ctx.admin.id}

      ctx.stranger
      |> hub(ctx.other.id, read_only: false)
      |> add_source(ctx.memory)
      |> assert_denied()
    end
  end

  describe "code mode" do
    test "a script searches and reads a hit, the call a hub call", ctx do
      answer =
        ctx.admin
        |> hub(ctx.site.id, group: "knowledge")
        |> lua_eval(~S"""
        local found = assert(cms.knowledge.search({ query = "refund" }))
        return { title = found.hits[1].title, note = found.hits[1].cite.note }
        """)

      assert %{"status" => "ok", "result" => %{"title" => "Refund policy", "note" => note}} =
               answer

      assert note == Routes.knowledge_note_path(ctx.note.id)
      assert ran(answer) == ["knowledge.search"]
    end
  end
end
