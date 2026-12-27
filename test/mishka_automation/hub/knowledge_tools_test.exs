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

  import MishkaAutomation.Test.Knowledge,
    only: [note!: 2, index!: 1, reader: 2, share_request: 1, stub_embedder: 2]

  import MishkaAutomation.Test.HubLua, only: [caller: 3, lua_eval: 2, lua_docs: 2, ran: 1]

  alias MishkaAutomation.Hub.{Catalog, Rules, Tool, ToolVectors}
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

  defmodule Broken do
    @moduledoc false
    def call(_data), do: raise("broken plugin")
  end

  defmodule BrokenHelp do
    @moduledoc false
    def optional?, do: true
    def call(_data), do: raise("broken help")
  end

  defp hub(user, site_id, opts \\ []),
    do: caller(user, site_id, Keyword.merge([client_name: "Claude Code"], opts))

  defp search(caller, query, args \\ %{}),
    do: call_tool(caller, "knowledge.search", Map.put(args, "query", query))

  defp titles(%{"hits" => hits}), do: Enum.map(hits, & &1["title"])

  defp note_add(skipped),
    do: Enum.find(skipped, &match?({KnowledgeNote, :add, _reason}, &1))

  defp cards(site_id),
    do: MishkaAutomation.Wait |> Ash.read!(tenant: site_id, authorize?: false) |> length()

  describe "find_tools on a site with an embedding model" do
    setup ctx do
      stub_embedder(ctx.site, [["note", "scribble"], ["workflow"]])
      %{caller: hub(ctx.admin, ctx.site.id), away: hub(ctx.stranger, ctx.other.id)}
    end

    defp named(%{tools: tools}), do: Enum.map(tools, & &1.name)

    test "a tool that says the same in other words is found, and the answer says by meaning",
         ctx do
      ref = watch_telemetry([ToolVectors.embedded_event()])
      site_id = ctx.site.id
      count = length(Catalog.for(ctx.caller, "all"))

      assert ToolVectors.found_by(site_id) == :meaning
      assert %{by: :words, tools: []} = Catalog.search(ctx.caller, "all", "scribble")

      assert_receive {[_, _, _, :embedded], ^ref, %{count: ^count},
                      %{site_id: ^site_id, ok?: true}}

      assert %{by: :meaning} = found = Catalog.search(ctx.caller, "all", "scribble")
      assert Enum.any?(named(found), &(&1 =~ "knowledge_note"))
      assert named(found) -- named(%{tools: Catalog.for(ctx.caller, "all")}) == []

      assert Catalog.find(ctx.caller, "all", "scribble") == []
      assert %{by: :words} = Catalog.search(ctx.caller, "all", "")

      # Nothing is embedded twice.
      Catalog.search(ctx.caller, "all", "workflow")
      refute_received {[_, _, _, :embedded], ^ref, _count, _meta}
    end

    test "a site with none, and a caller with no person, find by words", ctx do
      assert ToolVectors.found_by(ctx.other.id) == :words
      assert %{by: :words} = Catalog.search(ctx.away, "all", "scribble")

      tools = Catalog.for(ctx.caller, "all")
      assert ToolVectors.strengths(%{ctx.caller | open: true}, "scribble", tools) == :words
    end
  end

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

    test "knowledge.save is the one way to keep a note: the derived adds are left out, with their reason",
         ctx do
      names = MapSet.new(Catalog.tools(), & &1.name)

      for name <- ~w(automation:knowledge_note:add automation:knowledge_note:master_add
                     automation:knowledge_source:add automation:knowledge_source:master_add),
          do: refute(MapSet.member?(names, name), name)

      skipped = MishkaCmsCore.Agent.Actions.report(MishkaAutomation.Hooks.AgentActions).skipped

      assert {KnowledgeNote, :add, reason} = note_add(skipped)
      assert reason =~ "knowledge.save"

      caller = hub(ctx.admin, ctx.site.id, read_only: false)
      assert [%Tool{name: "knowledge.save"} | _rest] = Catalog.find(caller, "all", "save a note")

      assert [%Tool{name: "knowledge.save"} | _rest] =
               Catalog.find(caller, "knowledge", "save a note")
    end

    test "describe_tool says a note with no memory_id goes to the person's notebook", ctx do
      {:ok, tool} =
        ctx.admin
        |> hub(ctx.site.id, group: "knowledge", read_only: false)
        |> Catalog.describe("knowledge", "knowledge.save")

      schema = Tool.schema(tool)

      refute "memory_id" in (schema["properties"]["input"]["required"] || [])
      assert tool.summary =~ "With no memory_id it goes to your own notebook"
      assert %{"input" => %{"title" => _title}} = MishkaAutomation.Hub.Hints.example(schema)
    end

    test "describe_tool's example of knowledge.save is a whole note that passes the prechecks",
         ctx do
      caller = hub(ctx.admin, ctx.site.id, group: "knowledge", read_only: false)
      {:ok, tool} = Catalog.describe(caller, "knowledge", "knowledge.save")

      assert %{"example" => %{"input" => %{"title" => title, "text" => text}} = example} =
               MishkaAutomation.Hub.Hints.put(%{}, tool, Tool.schema(tool))

      assert title != "" and text != ""

      # Sent as it is, it is not refused before its card: it asks a person (or runs alone).
      assert {kept, _answer} = call_tool(caller, "knowledge.save", example)
      assert kept in [:asked, :ok]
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

    @tag :capture_log
    test "a plugin of search that failed refuses both reads, and an optional one is said (#299)",
         ctx do
      reads = ["knowledge.search", "knowledge.ask"]
      ask = &(ctx.admin |> hub(ctx.site.id) |> call_tool(&1, %{"query" => "refund"}))
      :ok = plug_in(Search.before_event(), BrokenHelp)

      for tool <- reads do
        assert %{"said" => said} = tool |> ask.() |> assert_allowed()
        assert said == "A plugin failed and was left out: #{inspect(BrokenHelp)}."
      end

      :ok = plug_in(Search.after_event(), Broken)

      for tool <- reads do
        answer = ask.(tool)
        assert inspect(answer) =~ "Refused: a plugin failed: #{inspect(Broken)}."
        refute inspect(answer) =~ "fourteen"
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

    test "into a shared memory it asks a person first until the site lets it run alone, as its risk says",
         ctx do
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
        assert %{"id" => id, "state" => "needs_approval", "said" => said} =
                 user
                 |> hub(ctx.site.id, read_only: false)
                 |> save(ctx.memory, title)
                 |> assert_allowed()

        assert said =~ "until then search does not find it"

        note = Ash.get!(KnowledgeNote, id, tenant: ctx.site.id, authorize?: false)
        assert %{state: :needs_approval, added_through: :agent, site_id: site_id} = note
        assert site_id == ctx.site.id
        assert %{origin: :held, to_scope: scope} = share_request(note)
        assert scope == note.scope
      end

      index!(ctx.site)
      answer = ctx.admin |> hub(ctx.site.id) |> search("agent") |> assert_allowed()
      assert titles(answer) == []
    end

    test "an agent that names no memory keeps the note in its person's notebook, the answer naming it",
         ctx do
      alone!(ctx, ctx.site.id)

      for user <- [ctx.admin, ctx.master] do
        assert %{"id" => id, "scope" => "personal", "memory_name" => "My notebook"} =
                 user
                 |> hub(ctx.site.id, read_only: false)
                 |> call_tool("knowledge.save", %{
                   "input" => %{"title" => "Orders ship on Monday", "text" => "On Monday."}
                 })
                 |> assert_allowed()

        note =
          KnowledgeNote
          |> Ash.get!(id, tenant: ctx.site.id, authorize?: false)
          |> Ash.load!([:memory], authorize?: false)

        assert %{scope: :personal, memory: %{kind: :personal, owner_id: owner_id}} = note
        assert owner_id == user.id
      end
    end

    test "with no memory it asks where the site says so, and its person's yes keeps it in the notebook",
         ctx do
      tool = %{name: "knowledge.save", missing?: false, locked?: false}

      {:ok, _set} =
        MishkaAutomation.Settings.StandIns.set_tool_policy(ctx.master, ctx.site.id, tool, :ask)

      person = reader(ctx.site, permissions: [@writer, "admin:dashboard:automation:decision"])
      caller = hub(person, ctx.site.id, read_only: false)

      assert {:asked, %{call: call_id, card: card_id}} =
               call_tool(caller, "knowledge.save", %{
                 "input" => %{"title" => "Asked, no memory", "text" => "Kept after a yes."}
               })

      %{decision: asked} =
        Ash.get!(MishkaAutomation.Wait, card_id, authorize?: false, tenant: ctx.site.id)

      assert asked["body"] =~ "Title: Asked, no memory"
      refute asked["body"] =~ "Version number"
      refute "Version number" in Enum.map(asked["look"]["rows"], & &1["name"])

      {:ok, _answered} =
        MishkaAutomation.Wait
        |> Ash.get!(card_id, authorize?: false, tenant: ctx.site.id)
        |> MishkaAutomation.Scope.update(
          :answer,
          %{answer: %{"answer" => "approved"}},
          person
        )

      assert {:ok, %{"memory_name" => "My notebook", "scope" => "personal"}} =
               MishkaAutomation.Hub.Call.status(caller, call_id)
    end

    test "an input the add refuses is answered at once, before any card opens", ctx do
      {:ok, theirs} = Knowledge.site_memory(ctx.other.id)
      caller = hub(ctx.admin, ctx.site.id, read_only: false)
      cards = cards(ctx.site.id)

      for {input, said} <- [
            {%{"memory_id" => theirs.id}, "memory_id: This memory is not on this site."},
            {%{"memory_id" => Ash.UUID.generate()},
             "memory_id: This memory is not on this site."},
            {%{"memory_id" => "not-an-id"}, "memory_id"},
            {%{"memory_id" => ctx.memory.id, "text" => nil}, "text: Write the text."},
            {%{"memory_id" => ctx.memory.id, "title" => nil}, "title"}
          ] do
        input = Map.merge(%{"title" => "Refused", "text" => "Never kept."}, input)

        assert {:refused, {:check, sentence}} =
                 call_tool(caller, "knowledge.save", %{"input" => input})

        assert sentence =~ said
      end

      assert cards(ctx.site.id) == cards
    end

    test "a master naming another site is checked on that site", ctx do
      {:ok, theirs} = Knowledge.site_memory(ctx.other.id)

      assert {:asked, _card} =
               ctx.master
               |> hub(ctx.site.id, read_only: false)
               |> call_tool(
                 "knowledge.save",
                 on_site(
                   %{
                     "input" => %{"memory_id" => theirs.id, "title" => "Theirs", "text" => "Ok."}
                   },
                   ctx.other
                 )
               )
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

    test "an address inside a private network is refused before a person is asked", ctx do
      cards = cards(ctx.site.id)

      assert {:refused, {:check, sentence}} =
               ctx.admin
               |> hub(ctx.site.id, read_only: false)
               |> call_tool("knowledge.add_source", %{
                 "input" => %{
                   "kind" => "crawl",
                   "address" => "https://10.1.2.3/docs",
                   "memory_id" => ctx.memory.id
                 }
               })

      assert sentence == "address: The address points inside a private network."
      assert cards(ctx.site.id) == cards
    end

    test "an address inside a private network is refused, and no source is kept", ctx do
      tool = %{name: "knowledge.add_source", missing?: false, locked?: false}

      {:ok, _} =
        MishkaAutomation.Settings.StandIns.set_tool_policy(ctx.master, ctx.site.id, tool, :alone)

      for address <- ["https://192.168.1.1/feed", "https://inside.example.com/feed.xml"] do
        reason =
          ctx.admin
          |> hub(ctx.site.id, read_only: false)
          |> call_tool("knowledge.add_source", %{
            "input" => %{"kind" => "feed", "address" => address, "memory_id" => ctx.memory.id}
          })
          |> assert_denied()

        assert inspect(reason) =~ "The address points inside a private network."
      end

      assert [] =
               Ash.read!(MishkaAutomation.KnowledgeSource, tenant: ctx.site.id, authorize?: false)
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
