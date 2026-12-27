# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.RunReadsTest do
  @moduledoc """
  A run reads nothing that belongs to one person alone, whoever it acts for and whichever way its
  step asks (ADR 0037, point 11): the rule is each record's own read policy, so it holds for a
  list, one row by its id, a count, an aggregate, a yes or no, a filter through a relation and a
  loaded relation.

  Every Knowledge resource is named here, with its personal row or with why it has none: a new one
  fails the test until it is. Each is read by a run of a step of an extension that passes nothing
  but its actor, of a "Use a CMS tool" step, of an agent step and of a script, by a memory run and
  by the child of a workflow that runs another, for a site admin and for a master. The same person
  outside a run, and their own agent key, read what is theirs.
  """

  # The step types, the stand-in's provider and the settings cache are every test's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.HubLua, only: [caller: 3, lua_eval: 2]
  import MishkaAutomation.Test.HubToolCase, only: [assert_allowed: 1, call_tool: 3, record_ids: 1]
  import MishkaAutomation.Test.Knowledge
  import MishkaAutomation.Test.Memory, only: [gate_heard: 0, plan!: 3]

  require Ash.Query

  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Hub.Catalog
  alias MishkaAutomation.{Knowledge, Memory, Run, Scope}

  alias MishkaAutomation.{
    KnowledgeCapture,
    KnowledgeItem,
    KnowledgeMemory,
    KnowledgeNote,
    KnowledgeNoteDay,
    KnowledgeNoteVersion,
    KnowledgePiece,
    KnowledgeRead,
    KnowledgeSearch,
    KnowledgeShareRequest,
    KnowledgeSource,
    KnowledgeSourceEntry,
    KnowledgeSpace,
    KnowledgeVector
  }

  alias MishkaAutomation.AI.StepType.Agent.Tools
  alias MishkaAutomation.Test.AI
  alias MishkaAutomation.Test.PersonalReads
  alias MishkaAutomation.Tools.Rights
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Settings

  # A word that only the person's own records hold.
  @word "Quillfeather"
  @phone "Call the #{@word} desk on +971 4 123 4567 before nine."

  # The Knowledge resources with nothing of one person's in them.
  @shared %{KnowledgeSpace => "the embedding model of a site"}

  @permissions [
    "admin:dashboard:automation:*",
    "admin:dashboard:automation:knowledge:write",
    "admin:dashboard:automation:knowledge:share",
    "admin:dashboard:automation:knowledge:manage"
  ]

  setup :automation_site

  setup ctx do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.PersonalReads)
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    {:ok, shared} = Knowledge.site_memory(ctx.site.id)

    admin = create_user_with_permissions!(@permissions, site_id: ctx.site.id)
    master = "*" |> List.wrap() |> create_user_with_permissions!([])
    people = %{admin: admin, master: AdminSite.acting(master, ctx.site.id)}

    stub_embedder(ctx.site, [[String.downcase(@word)]])
    %{people: people, shared: shared}
  end

  # One row of `person`'s own in every Knowledge resource that keeps such rows.
  defp own!(ctx, person) do
    note = note!(nil, title: "#{@word} plan", text: "The #{@word} plan.", actor: person)
    # A personal note in a memory everyone reads is its owner's alone too.
    note!(ctx.shared, title: "#{@word} in Site", text: @word, scope: :personal, actor: person)
    held = note!(nil, title: "#{@word} desk", text: @phone, actor: person, hold: "It waits.")
    ask = %{note_id: held.id, to_scope: :site, why: "All need it."}
    {:ok, _asked} = Scope.create(KnowledgeShareRequest, :ask, ask, person, ctx.site.id)
    index!(ctx.site)
    embed!(ctx.site)
    search(person, String.downcase(@word), site_id: ctx.site.id)

    memory = Ash.get!(KnowledgeMemory, note.memory_id, system(ctx))
    source = source!(memory, person, address: "https://docs.example.com/#{@word}.xml")

    entry =
      create!(KnowledgeSourceEntry, :keep, ctx, %{
        source_id: source.id,
        key: "one",
        title: "#{@word} entry",
        state: :kept
      })

    capture = capture!("text", %{text: @phone}, person, site_id: ctx.site.id)
    assert capture.state == :asking

    %{
      KnowledgeMemory => memory.id,
      KnowledgeNote => note.id,
      KnowledgeNoteVersion => one!(KnowledgeNoteVersion, ctx, note_id: note.id),
      KnowledgeNoteDay => one!(KnowledgeNoteDay, ctx, note_id: note.id),
      KnowledgeItem => item(note).id,
      KnowledgePiece => hd(pieces(note)).id,
      KnowledgeVector => one!(KnowledgeVector, ctx, piece_id: hd(pieces(note)).id),
      KnowledgeSearch => one!(KnowledgeSearch, ctx, by_id: person.id),
      KnowledgeShareRequest => share_request(held).id,
      KnowledgeSource => source.id,
      KnowledgeSourceEntry => entry.id,
      KnowledgeCapture => capture.id,
      KnowledgeRead => read!(ctx, note, person).id
    }
  end

  # What an older run read of a note that was its person's own.
  defp read!(ctx, note, person) do
    run = start_run!(%{workflow_id: peeking!(ctx, %{}).id, input: %{}}, opts(ctx))

    create!(KnowledgeRead, :keep, ctx, %{
      run_id: run.id,
      step_id: "old",
      note_id: note.id,
      title: note.title,
      scope: :personal,
      place: 1,
      rank: 1,
      outcome: :read,
      by_id: person.id
    })
  end

  defp system(ctx), do: [tenant: ctx.site.id, authorize?: false]

  defp create!(resource, action, ctx, input),
    do: resource |> Ash.Changeset.for_create(action, input, system(ctx)) |> Ash.create!()

  defp one!(resource, ctx, filter) do
    resource
    |> Ash.Query.filter(^filter)
    |> Ash.Query.limit(1)
    |> Ash.read_one!(system(ctx))
    |> Map.fetch!(:id)
  end

  defp workflow!(ctx, steps) do
    published_workflow!(
      %{
        project_id: ctx.project.id,
        draft: %{
          "meta" => %{"name" => "Reads"},
          "triggers" => [%{"type" => "manual"}],
          "groups" => [%{"key" => "g", "name" => "g"}],
          "steps" => Enum.map(steps, &Map.merge(%{"group" => "g", "name" => &1["id"]}, &1))
        }
      },
      opts(ctx)
    )
  end

  defp peeking!(ctx, ids) do
    workflow!(ctx, [
      %{
        "id" => "peek",
        "type" => "test.personal_reads",
        "settings" => %{"ids" => named(ids)}
      }
    ])
  end

  defp named(ids), do: Map.new(ids, fn {resource, id} -> {inspect(resource), id} end)

  defp run!(ctx, workflow, person) do
    {:ok, run} =
      Scope.create(Run, :start, %{workflow_id: workflow.id, input: %{}}, person, ctx.site.id)

    drain()
    Ash.get!(Run, run.id, system(ctx))
  end

  defp nothing_of!(ids, answered) do
    text = inspect(answered, limit: :infinity, printable_limit: :infinity)
    for {resource, id} <- ids, do: refute(text =~ id, inspect(resource))
  end

  defp output(run, step), do: get_in(run.data, ["steps", step, "output"])

  # The read tools of the resources with something of one person's, that need nothing given.
  defp list_tools(ids) do
    for tool <- Catalog.tools(),
        tool.risk == :read,
        is_map_key(ids, tool.resource),
        action = Ash.Resource.Info.action(tool.resource, tool.action),
        action.type == :read,
        Enum.all?(action.arguments, &(&1.allow_nil? or not is_nil(&1.default))),
        not String.contains?(tool.name, "master"),
        do: tool.name
  end

  test "every Knowledge resource is asked here, or says why nothing in it is one person's", ctx do
    known = Map.keys(own!(ctx, ctx.people.admin)) ++ Map.keys(@shared)

    knowledge =
      for resource <- Ash.Domain.Info.resources(MishkaAutomation),
          resource |> Module.split() |> List.last() |> String.starts_with?("Knowledge"),
          Ash.DataLayer.data_layer(resource) == AshPostgres.DataLayer,
          do: resource

    assert knowledge -- known == []
  end

  describe "a run reads nothing of its person's own" do
    test "in an extension's step that passes nothing but its actor", ctx do
      for {who, person} <- ctx.people do
        ids = own!(ctx, person)
        # The person reads each of them by hand, so what a run does not find is there.
        assert PersonalReads.missed(ids, person, ctx.site.id) == [], inspect(who)

        run = run!(ctx, peeking!(ctx, ids), person)
        assert run.state == :succeeded
        assert output(run, "peek")["found"] == [], inspect(who)
      end
    end

    test "in the child of a workflow that runs another", ctx do
      ids = own!(ctx, ctx.people.admin)
      child = peeking!(ctx, ids)

      parent =
        workflow!(ctx, [
          %{
            "id" => "other",
            "type" => "flow.subflow",
            "settings" => %{"workflow_id" => child.id, "input" => %{}}
          }
        ])

      run = run!(ctx, parent, ctx.people.admin)
      assert run.state == :succeeded
      assert get_in(output(run, "other"), ["steps", "peek", "output", "found"]) == []
    end

    test "in a memory run", ctx do
      {:ok, _on} = Settings.put(Memory.sites_key(), [ctx.site.id])
      gate_heard()

      for {who, person} <- ctx.people do
        ids = own!(ctx, person)

        step = %{
          "id" => "peek",
          "type" => "test.personal_reads",
          "settings" => %{"ids" => named(ids)}
        }

        plan = plan!([step], [], site_id: ctx.site.id)

        assert {:ok, %{output: %{"found" => []}}} = Memory.call(plan, %{}, actor: person),
               inspect(who)
      end
    end

    test "in a \"Use a CMS tool\" step, whichever tool lists it", ctx do
      ids = own!(ctx, ctx.people.admin)
      tools = list_tools(ids)
      assert "automation:knowledge_note:list" in tools

      by_hand = caller(ctx.people.admin, ctx.site.id, [])

      assert Enum.any?(tools, &(inspect(call_tool(by_hand, &1, %{})) =~ @word)),
             "the person's own agent key reads them"

      for {who, person} <- ctx.people do
        lacking = Rights.lacking(tools, person, ctx.site.id)

        steps =
          for {tool, at} <- Enum.with_index(tools -- Map.keys(lacking)),
              do: %{
                "id" => "s#{at}",
                "type" => "cms.tool_call",
                "settings" => %{"tool" => tool, "args" => %{}}
              }

        assert length(steps) > 5, inspect(who)
        run = run!(ctx, workflow!(ctx, steps), person)
        assert run.state == :succeeded, inspect(run.data)
        refute inspect(run.data, limit: :infinity, printable_limit: :infinity) =~ @word
        nothing_of!(ids, run.data)
      end
    end

    test "in an agent step, whichever tool its model calls", ctx do
      ids = own!(ctx, ctx.people.admin)
      tools = list_tools(ids)
      stand_in = AI.stand_in!()

      AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id, fallback: false)

      asked = Enum.map(tools, &{Tools.wire_name(&1, %{}), %{}})
      AI.expect_call(stand_in, {:tool_calls, asked})
      AI.expect_call(stand_in, {:text, "Done."})

      workflow =
        ctx
        |> workflow!([
          %{
            "id" => "agent",
            "type" => "ai.agent",
            "settings" => %{
              "prompt" => "Look.",
              "tools" => tools,
              "max_tokens" => 128,
              "max_tool_calls" => 20
            }
          }
        ])
        |> at_level!(4)

      run = run!(ctx, workflow, ctx.people.admin)
      assert run.state == :succeeded, inspect(run.data)

      turns = Ash.read!(MishkaAutomation.AgentTurn, system(ctx))

      answers =
        for %{"type" => "tool_result"} = part <- Enum.flat_map(turns, & &1.parts), do: part

      assert length(answers) == length(tools)
      refute inspect(turns, limit: :infinity, printable_limit: :infinity) =~ @word
      nothing_of!(ids, turns)
    end
  end

  describe "a script of a run" do
    test "finds nothing of its person's own, and keeps nothing for them alone", ctx do
      own!(ctx, ctx.people.admin)

      code = """
      local found = assert(knowledge.search("#{@word}"))
      local kept, why = knowledge.save({ title = "Mine", text = "Mine.", scope = "personal" })
      return { hits = #found.hits, kept = kept, why = why }
      """

      lua = %{"id" => "lua", "type" => "script.lua", "settings" => %{"code" => code}}
      run = run!(ctx, workflow!(ctx, [lua]), ctx.people.admin)
      assert %{"hits" => 0, "why" => why} = result = output(run, "lua")["result"]
      refute result["kept"]
      assert why =~ "keeps no personal note"
    end

    test "of the hub's code mode reads them for the person, never for a run", ctx do
      own!(ctx, ctx.people.admin)
      code = ~S'return hub.call("automation:knowledge_note:list", {})'

      by_hand = caller(ctx.people.admin, ctx.site.id, [])
      assert inspect(lua_eval(by_hand, code)) =~ @word

      origin = %{workflow_id: Ash.UUID.generate(), run_id: Ash.UUID.generate(), depth: 0}
      in_run = caller(ctx.people.admin, ctx.site.id, origin: origin)
      refute inspect(lua_eval(in_run, code)) =~ @word
    end
  end

  describe "the two ways a read says it comes from a run" do
    test "the mark on the actor and the origin in the context each hold alone", ctx do
      person = ctx.people.admin
      ids = own!(ctx, person)
      origin = %{workflow_id: Ash.UUID.generate(), run_id: Ash.UUID.generate(), depth: 0}

      assert PersonalReads.found(ids, Origin.acting(person, origin), ctx.site.id) == []

      assert PersonalReads.found(ids, person, ctx.site.id,
               context: %{shared: %{automation_origin: origin}}
             ) == []
    end

    test "a yes or no, a count and an order through what everyone reads tell nothing", ctx do
      person = ctx.people.admin
      own!(ctx, person)
      origin = %{workflow_id: Ash.UUID.generate(), run_id: Ash.UUID.generate(), depth: 0}
      about = %{notes: %{title: %{contains: @word}}}
      asks = Ash.Query.filter_input(KnowledgeMemory, about)
      shared = Ash.Query.filter(KnowledgeMemory, id == ^ctx.shared.id)

      by_hand = [actor: person, tenant: ctx.site.id]
      assert Ash.count!(asks, by_hand) == 2
      assert [%{notes_count: 1}] = shared |> Ash.Query.load(:notes_count) |> Ash.read!(by_hand)

      for in_run <- [
            [actor: Origin.acting(person, origin), tenant: ctx.site.id],
            [context: %{shared: %{automation_origin: origin}}] ++ by_hand
          ] do
        assert Ash.count!(asks, in_run) == 0
        assert [%{notes_count: 0}] = shared |> Ash.Query.load(:notes_count) |> Ash.read!(in_run)
      end

      asked = %{"filter" => %{"notes" => %{"title" => %{"contains" => @word}}}}
      tool = "automation:knowledge_memory:read"
      by_key = person |> caller(ctx.site.id, []) |> call_tool(tool, asked) |> assert_allowed()
      assert length(record_ids(by_key)) == 2

      in_run = caller(person, ctx.site.id, origin: origin)
      assert in_run |> call_tool(tool, asked) |> assert_allowed() |> record_ids() == []

      related = %{"filter" => %{"id" => %{"eq" => ctx.shared.id}}, "include" => ["notes"]}
      by_key = person |> caller(ctx.site.id, []) |> call_tool(tool, related) |> assert_allowed()
      assert [%{"notes" => [_held]}] = by_key["records"]
      assert %{"records" => [%{"notes" => []}]} = assert_allowed(call_tool(in_run, tool, related))
    end

    test "a run still reads its project's notes and the site's", ctx do
      note = note!(ctx.shared, title: "Lanterns", text: "Lanterns.", actor: ctx.people.admin)
      origin = %{workflow_id: Ash.UUID.generate(), run_id: Ash.UUID.generate(), depth: 0}

      for person <- Map.values(ctx.people) do
        actor = Origin.acting(person, origin)
        assert [%{id: id}] = Ash.read!(KnowledgeNote, actor: actor, tenant: ctx.site.id)
        assert id == note.id
      end
    end
  end
end
