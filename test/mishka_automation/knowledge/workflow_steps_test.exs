# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.WorkflowStepsTest do
  @moduledoc """
  Knowledge in workflows (#241), end to end: a published workflow keeps a note in one run and
  finds it in a later one, as a site person; a workflow of another project and another site never
  find it, and no run reads or writes a personal note or a notebook, not even its own person's; a step run again after a crash keeps one note; a
  run's job makes its reader once; and Knowledge's "Read by runs today" hears each search.
  """
  # Runs go through the job queue, and the step types are plugins on global events.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge,
    only: [memory!: 2, note!: 2, index!: 1, item: 1, linked_memory!: 3, share_request: 1]

  require Ash.Query

  alias MishkaAutomation.{Knowledge, KnowledgeMemory, KnowledgeNote, KnowledgeRead, Run}
  alias MishkaAutomation.Knowledge.{RunReaders, Search}
  alias MishkaAutomation.StepType.KnowledgeSave

  setup :automation_site

  setup ctx do
    {:ok, _made} = Knowledge.ensure_memories(ctx.site.id)
    memory = project_memory(ctx.site, ctx.project)

    {:ok, memory} =
      memory
      |> Ash.Changeset.for_update(:update, %{bot_notes_wait: false}, opts(ctx))
      |> Ash.update()

    person =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:automation:knowledge:write"],
        site_id: ctx.site.id
      )

    %{memory: memory, person: person}
  end

  defp project_memory(site, project) do
    KnowledgeMemory
    |> Ash.Query.filter(origin == :project and project_id == ^project.id)
    |> Ash.read_one!(tenant: site.id, authorize?: false)
  end

  defp save_step(settings \\ %{}),
    do: %{
      "id" => "keep",
      "group" => "g",
      "type" => "knowledge.save",
      "name" => "Keep",
      "settings" =>
        Map.merge(
          %{
            "title" => "Order {{input.order}} asked",
            "text" => "The customer of order {{input.order}} asked how long a refund takes."
          },
          settings
        )
    }

  defp search_step(settings \\ %{}),
    do: %{
      "id" => "find",
      "group" => "g",
      "type" => "knowledge.search",
      "name" => "Find",
      "settings" => Map.merge(%{"query" => "{{input.question}}"}, settings)
    }

  defp workflow!(ctx, steps, attrs \\ %{}) do
    draft =
      Map.merge(
        %{
          "meta" => %{"name" => "Answers #{System.unique_integer([:positive])}"},
          "triggers" => [%{"type" => "manual"}],
          "groups" => [%{"key" => "g", "name" => "g"}],
          "steps" => steps
        },
        Map.drop(attrs, [:project_id, :actor])
      )

    published_workflow!(
      %{project_id: attrs[:project_id] || ctx.project.id, draft: draft},
      opts(ctx, attrs[:actor] || ctx.person)
    )
  end

  defp run!(ctx, workflow, input, actor \\ nil) do
    run = start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx, actor || ctx.person))
    drain()
    Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false)
  end

  defp notes(ctx),
    do:
      KnowledgeNote
      |> Ash.Query.sort(inserted_at: :asc)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

  test "a workflow keeps a note in one run and finds it in a later one, as its person", ctx do
    saved = watch_telemetry([KnowledgeSave.saved_event()])
    keeper = workflow!(ctx, [save_step()])

    run = run!(ctx, keeper, %{"order" => 42})
    assert run.state == :succeeded
    assert run.data["steps"]["keep"]["outcome"] == "saved"

    assert [note] = notes(ctx)

    assert %{"waits" => false, "said" => "Kept. Search finds it.", "note_id" => kept_id} =
             run.data["steps"]["keep"]["output"]

    assert kept_id == note.id

    assert %{
             title: "Order 42 asked",
             scope: :workflow,
             added_through: :workflow,
             state: :fresh,
             workflow_id: workflow_id,
             project_id: project_id,
             memory_id: memory_id
           } = note

    assert {workflow_id, project_id, memory_id} == {keeper.id, ctx.project.id, ctx.memory.id}
    run_id = run.id

    assert_received {_event, ^saved, %{count: 1},
                     %{run_id: ^run_id, step_id: "keep", scope: :workflow}}

    # Another workflow, whose search reads as wide as its own workflow, does not read it.
    spans = watch_telemetry([Search.span_event() ++ [:start]])
    finder = workflow!(ctx, [search_step(%{"widest" => "workflow"})])
    later = run!(ctx, finder, %{"question" => "how long a refund takes"})

    assert later.data["steps"]["find"]["outcome"] == "nothing",
           "another workflow's workflow note is not read"

    assert_received {_span, ^spans, _m, %{caller: :step}}

    both = workflow!(ctx, [save_step(), search_step()])
    one = run!(ctx, both, %{"order" => 7, "question" => "how long a refund takes"})
    assert one.state == :succeeded
    index!(ctx.site)
    two = run!(ctx, both, %{"order" => 8, "question" => "how long a refund takes"})

    assert %{"outcome" => "found", "output" => %{"hits" => hits}} = two.data["steps"]["find"]
    assert "Order 7 asked" in Enum.map(hits, & &1["title"])
    refute "Order 42 asked" in Enum.map(hits, & &1["title"])

    reads =
      KnowledgeRead
      |> Ash.Query.filter(run_id == ^two.id)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    assert %{step_id: "find", by_id: by_id} = Enum.find(reads, &(&1.title == "Order 7 asked"))
    assert by_id == ctx.person.id
  end

  test "an admin's memory for one project is read by that project's workflow, never another's",
       ctx do
    other_project = create_project!([name: "Elsewhere"], opts(ctx))
    {:ok, _made} = Knowledge.ensure_memories(ctx.site.id)

    own =
      memory!(ctx.site,
        kind: :project,
        project_id: ctx.project.id,
        name: "Returns",
        actor: ctx.admin
      )

    note!(own,
      title: "Return window",
      text: "Returns are open for thirty days.",
      scope: :site,
      actor: ctx.admin
    )

    index!(ctx.site)

    asking = search_step(%{"query" => "returns open thirty days"})

    ours = run!(ctx, workflow!(ctx, [asking], %{actor: ctx.admin}), %{}, ctx.admin)
    assert %{"outcome" => "found", "output" => %{"count" => 1}} = ours.data["steps"]["find"]

    theirs =
      run!(
        ctx,
        workflow!(ctx, [asking], %{project_id: other_project.id, actor: ctx.admin}),
        %{},
        ctx.admin
      )

    assert theirs.data["steps"]["find"]["outcome"] == "nothing",
           "a workflow of another project does not read a project's memory, not even as an admin"
  end

  test "a workflow reads only the memories it names, and keeps notes where it says", ctx do
    named = memory!(ctx.site, name: "Support", bot_notes_wait: false, actor: ctx.admin)
    {:ok, site} = Knowledge.site_memory(ctx.site.id)
    note!(site, title: "Shipping", text: "Shipping takes two days.", actor: ctx.admin)

    note!(named,
      title: "Shipping desk",
      text: "Shipping questions go to the desk.",
      actor: ctx.admin
    )

    index!(ctx.site)

    knowledge = %{"knowledge" => %{"reads" => [named.id], "writes" => named.id}}
    workflow = workflow!(ctx, [save_step(), search_step()], knowledge)
    run = run!(ctx, workflow, %{"order" => 1, "question" => "shipping"})

    assert %{"output" => %{"hits" => hits}} = run.data["steps"]["find"]
    assert Enum.map(hits, & &1["title"]) == ["Shipping desk"]
    assert [%{memory_id: memory_id}] = Enum.filter(notes(ctx), &(&1.title == "Order 1 asked"))
    assert memory_id == named.id
  end

  test "a run never reads a personal note, not even of the person who started it", ctx do
    note!(nil,
      title: "My shortcut",
      text: "My shortcut for refunds is the blue form.",
      actor: ctx.person
    )

    {:ok, site_memory} = Knowledge.site_memory(ctx.site.id)

    note!(site_memory,
      title: "My other shortcut",
      text: "My other shortcut for refunds is the blue form too.",
      scope: :personal,
      actor: ctx.person
    )

    index!(ctx.site)
    assert {:ok, %{hits: [_, _]}} = Knowledge.search("blue form shortcut", ctx.person)

    workflow = workflow!(ctx, [search_step(%{"query" => "blue form shortcut"})])

    for actor <- [ctx.person, ctx.admin] do
      run = run!(ctx, workflow, %{}, actor)
      assert run.data["steps"]["find"]["outcome"] == "nothing"
    end
  end

  test "a run keeps no note in a notebook, not even its own person's", ctx do
    %{memory_id: notebook_id} = note!(nil, title: "Mine", text: "My own.", actor: ctx.person)
    notebook = Ash.get!(KnowledgeMemory, notebook_id, tenant: ctx.site.id, authorize?: false)
    assert notebook.kind == :personal

    run = run!(ctx, workflow!(ctx, [save_step(%{"memory_id" => notebook.id})]), %{"order" => 5})

    refute run.data["steps"]["keep"]["outcome"] == "saved"
    assert [%{title: "Mine"}] = notes(ctx)
  end

  test "the Builder's memory pickers offer no notebook", ctx do
    note!(nil, title: "Mine", text: "My own note.", actor: ctx.person)

    choices =
      MishkaAutomation.Builder.KnowledgeSetup.choices(%{site_id: ctx.site.id, actor: ctx.person})

    names = Enum.map(choices, &elem(&1, 0))
    assert names != []

    kinds =
      KnowledgeMemory
      |> Ash.Query.filter(id in ^Enum.map(choices, &elem(&1, 1)))
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)
      |> Enum.map(& &1.kind)

    refute :personal in kinds
  end

  test "another site's notes are never found", ctx do
    other = create_site!()
    stranger = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)
    {:ok, theirs} = Knowledge.site_memory(other.id)
    note!(theirs, title: "Their refunds", text: "Refunds take ninety days.", actor: stranger)
    index!(other)

    run = run!(ctx, workflow!(ctx, [search_step(%{"query" => "refunds ninety days"})]), %{})
    assert run.data["steps"]["find"]["outcome"] == "nothing"
  end

  test "a run-scope note is read by its own run and by no later run", ctx do
    workflow =
      workflow!(ctx, [save_step(%{"scope" => "run"}), search_step(%{"query" => "refund takes"})])

    first = run!(ctx, workflow, %{"order" => 3})
    assert [%{scope: :run, run_id: run_id}] = notes(ctx)
    assert run_id == first.id
    index!(ctx.site)

    later = run!(ctx, workflow, %{"order" => 4})
    titles = Enum.map(later.data["steps"]["find"]["output"]["hits"], & &1["title"])
    refute "Order 3 asked" in titles
  end

  @tag :capture_log
  test "a step run again after a crash keeps one note", ctx do
    workflow = workflow!(ctx, [save_step()])
    run = start_run!(%{workflow_id: workflow.id, input: %{"order" => 5}}, opts(ctx, ctx.person))

    :ok = crash_after_step(run, ctx.person)
    drain()

    assert Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false).state == :succeeded
    assert [%{title: "Order 5 asked"}] = notes(ctx)
  end

  test "each run keeps its own note: the step's effect is keyed by the run, the step and its visit",
       ctx do
    workflow = workflow!(ctx, [save_step(%{"title" => "Refund asked"})])

    runs = for _ <- 1..3, do: run!(ctx, workflow, %{"order" => 9})

    assert Enum.all?(runs, &(&1.state == :succeeded))
    kept = notes(ctx)
    assert [_, _, _] = kept

    assert kept |> Enum.map(& &1.added_in_run_id) |> Enum.sort() ==
             runs |> Enum.map(& &1.id) |> Enum.sort()
  end

  @tag :capture_log
  test "Keep a note in a memory that keeps no notes fails its step with the reason, keeps nothing",
       ctx do
    plug_in(
      MishkaAutomation.Knowledge.Source.event(),
      MishkaAutomation.Test.KnowledgeShelf.Sources
    )

    docs = linked_memory!(ctx.site, "test.shelf", actor: ctx.admin, name: "Docs check")

    run = run!(ctx, workflow!(ctx, [save_step(%{"memory_id" => docs.id})]), %{"order" => 5})

    assert run.state == :failed
    refute run.data["steps"]["keep"]["outcome"] == "saved"
    assert run.error =~ "Docs check"
    assert run.error =~ "reads its pages where they are, so it keeps no notes."
    assert notes(ctx) == []

    assert MishkaAutomation.Effect
           |> Ash.Query.filter(run_id == ^run.id)
           |> Ash.read!(tenant: ctx.site.id, authorize?: false) == []
  end

  test "Keep it in offers only memories the person may keep notes in", ctx do
    plug_in(
      MishkaAutomation.Knowledge.Source.event(),
      MishkaAutomation.Test.KnowledgeShelf.Sources
    )

    docs = linked_memory!(ctx.site, "test.shelf", actor: ctx.admin, name: "Docs check")
    context = %{site_id: ctx.site.id, actor: ctx.person}

    assert docs.id in Enum.map(
             MishkaAutomation.Builder.KnowledgeSetup.choices(context),
             &elem(&1, 1)
           )

    writable = MishkaAutomation.Builder.KnowledgeSetup.writable_choices(context)
    refute docs.id in Enum.map(writable, &elem(&1, 1))
    assert ctx.memory.id in Enum.map(writable, &elem(&1, 1))

    opts =
      context
      |> Map.put(:writable, writable)
      |> KnowledgeSave.setup_keys()
      |> Enum.find(&(&1[:name] == :memory_id))

    refute docs.id in Enum.map(opts[:options], &elem(&1, 1))
  end

  test "a sandbox run's Lua knowledge.save writes down the note and keeps none, a real run keeps it",
       ctx do
    lua = %{
      "id" => "lua",
      "group" => "g",
      "type" => "script.lua",
      "name" => "Lua",
      "settings" => %{
        "code" => ~S"""
        local kept = assert(knowledge.save({ title = "Lua refund", text = "Lua refund note." }))
        return { id = kept.id, state = kept.state, title = kept.title }
        """
      }
    }

    workflow = workflow!(ctx, [lua])
    tried = start_run!(%{workflow_id: workflow.id, sandbox: true}, opts(ctx, ctx.person))
    drain()
    tried = Ash.get!(Run, tried.id, tenant: ctx.site.id, authorize?: false)

    assert tried.state == :succeeded

    assert %{"state" => "recorded", "title" => "Lua refund"} =
             result =
             tried.data["steps"]["lua"]["output"]["result"]

    refute Map.has_key?(result, "id")
    assert Enum.any?(tried.data["steps"]["lua"]["output"]["log"], &(&1 =~ "recorded, not kept"))
    assert notes(ctx) == []

    real = run!(ctx, workflow, %{})
    assert %{"state" => "fresh", "id" => id} = real.data["steps"]["lua"]["output"]["result"]
    assert [%{id: ^id, title: "Lua refund"}] = notes(ctx)
  end

  test "at level 1 the card before the step shows the note it keeps, filled from the run", ctx do
    run =
      ctx |> workflow!([save_step(%{"text" => "Order {{input.order}} came."})]) |> at_level!(1)

    run = run!(ctx, run, %{"order" => 7})
    assert run.state == :waiting and notes(ctx) == []

    [card] = MishkaAutomation.list_waits!(opts(ctx)) |> Enum.filter(&(&1.run_id == run.id))
    assert %{"level_gate" => true, "look" => %{"on_card" => true, "rows" => rows}} = card.decision
    values = Map.new(rows, &{&1["name"], &1["value"]})

    assert %{"Text" => "Order 7 came.", "Who will find it" => reach, "Memory" => memory} = values
    assert {memory, reach} == {ctx.memory.name, "its workflow"}
  end

  test "a note waits for a person while its memory says so", ctx do
    {:ok, _waits} =
      ctx.memory
      |> Ash.Changeset.for_update(:update, %{bot_notes_wait: true}, opts(ctx))
      |> Ash.update()

    run = run!(ctx, workflow!(ctx, [save_step()]), %{"order" => 6})
    assert [%{state: :needs_approval, added_through: :workflow} = note] = notes(ctx)

    assert %{"waits" => true, "said" => said, "note_id" => kept_id} =
             run.data["steps"]["keep"]["output"]

    assert {kept_id, said =~ "search does not find it"} == {note.id, true}
    assert note.held_reason == "A note from a workflow waits for a person."
    assert %{origin: :held, why: why} = share_request(note)
    assert why == note.held_reason
  end

  test "a private text a step keeps is held back for a person, and no later run finds it", ctx do
    text = "Ask the lantern desk on +971 4 123 4567."
    keeper = workflow!(ctx, [save_step(%{"text" => text}), search_step()])

    finds = fn order ->
      ctx
      |> run!(keeper, %{"order" => order, "question" => "lantern desk"})
      |> get_in([Access.key(:data), "steps", "find", "output", "hits"])
      |> Enum.map(& &1["title"])
    end

    assert finds.(7) == []
    assert [%{state: :fresh} = note] = notes(ctx)
    index!(ctx.site)
    assert %{state: :failed, private: [:phone]} = item = item(note)
    assert finds.(8) == []

    {:ok, _item} = MishkaAutomation.Scope.update(item, :index_anyway, %{}, ctx.admin)
    index!(ctx.site)
    assert finds.(9) == ["Order 7 asked"]
  end

  test "a run's job makes its reader once, and Read by runs today hears each search", ctx do
    {:ok, site} = Knowledge.site_memory(ctx.site.id)
    note!(site, title: "Refund policy", text: "Refunds take fourteen days.", actor: ctx.admin)
    index!(ctx.site)
    readers = watch_telemetry([RunReaders.event()])
    topic = "automation:knowledge_search:#{ctx.site.id}:logged"
    :ok = Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic)

    twice = [
      search_step(%{"query" => "refunds"}),
      Map.put(search_step(%{"query" => "fourteen days"}), "id", "again")
    ]

    run = run!(ctx, workflow!(ctx, twice), %{})
    assert %{"outcome" => "found"} = run.data["steps"]["again"]

    run_id = run.id
    assert_received {_made, ^readers, %{count: 1}, %{run_id: ^run_id, kept: false}}
    assert_received {_kept, ^readers, %{count: 1}, %{run_id: ^run_id, kept: true}}
    assert_received %Phoenix.Socket.Broadcast{topic: ^topic}
    assert_received %Phoenix.Socket.Broadcast{topic: ^topic}
  end
end
