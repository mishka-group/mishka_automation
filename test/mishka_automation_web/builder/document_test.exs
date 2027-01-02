# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.DocumentTest do
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.Resources.Validations.ScriptWriter
  alias MishkaAutomation.Workflow
  alias MishkaAutomationWeb.Builder.Document
  alias MishkaCmsBuilder.Graph
  alias MishkaCmsBuilder.Graph.Op
  alias MishkaCmsCore.Runtime.States.SettingsState

  @area "admin:dashboard:automation:workflow"

  @draft %{
    "meta" => %{"name" => "Publish a post"},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [
      %{"key" => "collect", "name" => "Collect", "x" => 40, "y" => 40},
      %{"key" => "decide", "name" => "Decide", "mode" => "in_order", "x" => 400, "y" => 40}
    ],
    "steps" => [
      %{
        "id" => "fetch",
        "group" => "collect",
        "type" => "http",
        "name" => "Fetch the page",
        "settings" => %{"url" => "https://example.com"}
      },
      %{
        "id" => "approve",
        "group" => "decide",
        "type" => "approval",
        "name" => "Approve the post",
        "settings" => %{"prompt" => "Go?", "answered_by" => ["role:publisher"]}
      }
    ],
    "pipes" => [
      %{"from" => "collect", "to" => "decide"},
      %{
        "from" => "decide",
        "to" => "collect",
        "label" => "Redo",
        "tone" => "loop",
        "max_visits" => 2
      }
    ]
  }

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!(%{name: "Content"}, actor: admin, tenant: site.id)

    workflow =
      create_workflow!(
        %{name: "Publish a post", project_id: project.id, draft: @draft},
        actor: admin,
        tenant: site.id
      )

    %{
      admin: admin,
      site: site,
      workflow: workflow,
      stranger: create_user_with_permissions!([@area], site_id: create_site!().id)
    }
  end

  defp ctx(%{admin: admin, workflow: workflow}), do: %{actor: admin, id: workflow.id}

  test "load turns the draft into the builder's graph, ids and places kept", %{} = ctx do
    assert {:ok, loaded} = Document.load(ctx(ctx))
    assert %Graph{} = graph = loaded.document
    assert unmarked(loaded.title) == "Publish a post"

    assert [%{id: "collect", x: 40, label: "Collect"}, %{id: "decide", x: 400}] =
             graph.containers

    assert [
             %{id: "trigger", type: "trigger", container: "collect", label: "By hand"},
             %{id: "fetch", container: "collect"},
             %{id: "approve", container: "decide"}
           ] = graph.nodes

    assert [%{id: "p1", from: "collect"}, %{id: "p2", label: "Redo, at most 2 runs", tone: :loop}] =
             graph.edges
  end

  test "load says when the workflow was last written, the clock save answers too",
       %{workflow: workflow} = ctx do
    assert {:ok, %{saved_at: opened}} = Document.load(ctx(ctx))
    assert opened == workflow.updated_at

    {:ok, %{document: graph}} = Document.load(ctx(ctx))
    assert {:ok, %{saved_at: saved}} = Document.save(Graph.dump(graph), ctx(ctx))
    assert {:ok, %{saved_at: ^saved}} = Document.load(ctx(ctx))
  end

  test "load names the site's zone, which \"Saved\" is written in", ctx do
    site_zone!(ctx, "Asia/Tokyo")

    on_exit(fn -> SettingsState.delete(ctx.site.id, MishkaAutomation.SiteClock.setting()) end)

    master = create_user_with_permissions!([@area])

    for actor <- [ctx.admin, master],
        do: assert({:ok, %{zone: "Asia/Tokyo"}} = Document.load(%{ctx(ctx) | actor: actor}))
  end

  describe "the draft stamp" do
    test "an older session's save is refused and the workflow keeps the newer draft", ctx do
      {:ok, %{document: graph, stamp: stamp}} = Document.load(ctx(ctx))
      from_a = graph |> Graph.dump() |> named("fetch", "From A")
      from_b = graph |> Graph.dump() |> named("fetch", "From B")

      assert {:ok, %{stamp: newer}} = Document.save(from_b, stamped(ctx, stamp))
      assert elem(newer, 0) == elem(stamp, 0) + 1

      assert {:error, "Someone saved a newer draft; reload to see it."} =
               Document.save(from_a, stamped(ctx, stamp))

      assert {:ok, %{document: kept, stamp: ^newer}} = Document.load(ctx(ctx))
      assert Graph.get(kept, "fetch").label == "From B"

      assert {:ok, %{stamp: next}} = Document.save(from_a, stamped(ctx, newer))
      assert elem(next, 0) == elem(newer, 0) + 1
    end

    test "a publish or a pause between two saves leaves the stamp, so the next save goes through",
         %{admin: admin, workflow: workflow} = ctx do
      {:ok, %{document: graph, stamp: stamp}} = Document.load(ctx(ctx))
      document = Graph.dump(graph)

      assert {:ok, published} =
               MishkaAutomation.Scope.update(workflow, :publish, %{note: "First"}, admin)

      assert {:ok, %{stamp: ^stamp}} = Document.load(ctx(ctx))
      assert {:ok, %{stamp: saved}} = Document.save(document, stamped(ctx, stamp))

      assert {:ok, _paused} = MishkaAutomation.Scope.update(published, :pause, %{}, admin)
      assert {:ok, %{stamp: ^saved}} = Document.load(ctx(ctx))
      assert {:ok, %{stamp: _next}} = Document.save(document, stamped(ctx, saved))
    end

    test "a restore between two saves moves the stamp, so the older session's save is refused",
         %{admin: admin, workflow: workflow, site: site} = ctx do
      {:ok, published} = MishkaAutomation.Scope.update(workflow, :publish, %{note: "v1"}, admin)

      %{live_version: first} =
        Ash.load!(published, [:live_version], actor: admin, tenant: site.id)

      {:ok, %{document: graph, stamp: stamp}} = Document.load(ctx(ctx))
      document = named(Graph.dump(graph), "fetch", "Fetch it again")

      assert {:ok, restored} =
               MishkaAutomation.Scope.update(published, :restore, %{version_id: first.id}, admin)

      assert restored.draft_revision == elem(stamp, 0) + 1

      assert {:error, "Someone saved a newer draft; reload to see it."} =
               Document.save(document, stamped(ctx, stamp))

      assert {:ok, %{stamp: newer}} = Document.load(ctx(ctx))
      assert {:ok, %{stamp: _next}} = Document.save(document, stamped(ctx, newer))
    end

    test "a level lowered between two saves leaves the stamp, and the save keeps the lower level",
         %{admin: admin, workflow: workflow} = ctx do
      {:ok, %{document: graph, stamp: stamp}} = Document.load(ctx(ctx))

      assert {:ok, lowered} =
               MishkaAutomation.Scope.update(
                 workflow,
                 :lower_level,
                 %{level: 1, reason: "Too early"},
                 admin
               )

      assert lowered.draft_revision == elem(stamp, 0)
      assert {:ok, _saved} = Document.save(Graph.dump(graph), stamped(ctx, stamp))

      kept = Ash.get!(Workflow, workflow.id, action: :read_any, actor: admin)
      assert kept.level == 1
      assert kept.draft["limits"]["level"] == 1
    end

    test "a rename from the builder between two saves leaves the stamp, and the save keeps the new name",
         %{admin: admin, workflow: workflow} = ctx do
      {:ok, %{document: graph, stamp: stamp}} = Document.load(ctx(ctx))

      assert {:ok, _renamed} =
               MishkaAutomation.Builder.RenameWorkflow
               |> Ash.Changeset.for_create(
                 :rename,
                 %{workflow_id: workflow.id, name: "Publish well", description: "Posts it"},
                 actor: admin
               )
               |> Ash.create()

      assert {:ok, %{stamp: ^stamp}} = Document.load(ctx(ctx))
      assert {:ok, _saved} = Document.save(Graph.dump(graph), stamped(ctx, stamp))

      kept = Ash.get!(Workflow, workflow.id, action: :read_any, actor: admin)
      assert kept.name == "Publish well"
      assert kept.draft["meta"]["name"] == "Publish well"
      assert kept.draft["meta"]["description"] == "Posts it"
    end

    test "a save handed no stamp writes over what the workflow holds", ctx do
      {:ok, %{document: graph, stamp: stamp}} = Document.load(ctx(ctx))
      assert {:ok, _saved} = Document.save(Graph.dump(graph), stamped(ctx, stamp))
      assert {:ok, %{stamp: written}} = Document.save(Graph.dump(graph), ctx(ctx))
      assert elem(written, 0) == elem(stamp, 0) + 2
    end
  end

  defp stamped(ctx, stamp), do: Map.put(ctx(ctx), :stamp, stamp)

  describe "the memory limits How it runs writes" do
    # How it runs puts the limits in the draft without moving the stamp's revision (#163).
    defp limits!(ctx, limits) do
      workflow = Ash.get!(Workflow, ctx.workflow.id, actor: ctx.admin, tenant: ctx.site.id)

      {:ok, _saved} =
        MishkaAutomation.control_workflow_memory(workflow, %{limits: limits},
          actor: ctx.admin,
          tenant: ctx.site.id
        )
    end

    defp memory(ctx) do
      workflow = Ash.get!(Workflow, ctx.workflow.id, actor: ctx.admin, tenant: ctx.site.id)
      workflow.draft["limits"]["memory"]
    end

    defp code_view(document, memory),
      do: %{
        document
        | meta: put_in(document.meta, ["draft", Access.key("limits", %{}), "memory"], memory)
      }

    test "a session that left them alone keeps the ones the form saved", ctx do
      {:ok, %{document: graph, stamp: stamp}} = Document.load(ctx(ctx))
      limits!(ctx, %{on_full: "spill", keep_failures: 9})

      document = graph |> Graph.dump() |> named("fetch", "Fetch it")
      assert {:ok, %{stamp: saved}} = Document.save(document, stamped(ctx, stamp))
      assert %{"on_full" => "spill", "keep_failures" => 9} = memory(ctx)

      assert {:ok, _next} = Document.save(document, stamped(ctx, saved))
      assert %{"on_full" => "spill", "keep_failures" => 9} = memory(ctx)
    end

    test "a change in the Code view is saved", ctx do
      {:ok, %{document: graph, stamp: stamp}} = Document.load(ctx(ctx))
      edited = %{"on_full" => "spill", "sample_every" => 3}
      document = graph |> Graph.dump() |> code_view(edited)

      assert {:ok, %{stamp: saved}} = Document.save(document, stamped(ctx, stamp))
      assert memory(ctx) == edited
      assert {:ok, %{stamp: ^saved}} = Document.load(ctx(ctx))
    end

    test "a Code view change over newer ones the form saved is refused as stale", ctx do
      {:ok, %{document: graph, stamp: stamp}} = Document.load(ctx(ctx))
      limits!(ctx, %{keep_failures: 9})
      document = graph |> Graph.dump() |> code_view(%{"on_full" => "spill"})

      assert {:error, "Someone saved a newer draft; reload to see it."} =
               Document.save(document, stamped(ctx, stamp))

      assert %{"keep_failures" => 9, "on_full" => "reject"} = memory(ctx)
    end
  end

  defp named(document, id, label),
    do: %{
      document
      | nodes: Enum.map(document.nodes, &if(&1.id == id, do: %{&1 | label: label}, else: &1))
    }

  test "a draft read back from the graph is the draft that was stored", ctx do
    {:ok, %{document: graph}} = Document.load(ctx(ctx))
    draft = Document.to_draft(graph)

    assert draft["triggers"] == @draft["triggers"]
    assert Enum.map(draft["groups"], & &1["key"]) == ["collect", "decide"]
    assert Enum.map(draft["steps"], & &1["id"]) == ["fetch", "approve"]
    assert [%{"to" => "decide"}, %{"label" => "Redo", "max_visits" => 2}] = draft["pipes"]
  end

  test "a save keeps the draft's other triggers and their start groups as they were", ctx do
    second = %{"type" => "webhook", "key" => "refund", "group" => "back"}

    draft =
      @draft
      |> Map.put("triggers", [%{"type" => "manual"}, second])
      |> Map.update!(
        "groups",
        &(&1 ++ [%{"key" => "back", "name" => "Refunds", "x" => 40, "y" => 400}])
      )
      |> Map.update!(
        "steps",
        &(&1 ++
            [
              %{
                "id" => "back",
                "group" => "back",
                "type" => "delay",
                "name" => "Back",
                "settings" => %{"seconds" => 60}
              }
            ])
      )

    {:ok, _saved} =
      MishkaAutomation.save_draft(ctx.workflow, draft, actor: ctx.admin, tenant: ctx.site.id)

    {:ok, %{document: graph}} = Document.load(ctx(ctx))
    assert {:ok, %{problems: []}} = Document.save(Graph.dump(graph), ctx(ctx))

    reloaded = Ash.get!(Workflow, ctx.workflow.id, actor: ctx.admin, tenant: ctx.site.id)

    assert [%{"type" => "manual"}, %{"key" => "refund", "group" => "back_group"}] =
             reloaded.draft["triggers"]

    assert "back_group" in Enum.map(reloaded.draft["groups"], & &1["key"])
  end

  describe "several starts" do
    # The main start in Collect, a second one in Refunds with its own step.
    defp two_starts do
      @draft
      |> Map.put("triggers", [
        %{"type" => "manual"},
        %{"type" => "webhook", "key" => "trigger_2", "group" => "refunds"}
      ])
      |> Map.update!(
        "groups",
        &(&1 ++ [%{"key" => "refunds", "name" => "Refunds", "x" => 40, "y" => 400}])
      )
      |> Map.update!(
        "steps",
        &(&1 ++
            [
              %{
                "id" => "pause",
                "group" => "refunds",
                "type" => "delay",
                "name" => "Pause",
                "settings" => %{"seconds" => 60}
              }
            ])
      )
    end

    defp graph_of(draft) do
      {:ok, graph} = draft |> Document.to_graph() |> Graph.builder()
      graph
    end

    test "each start is a trigger node first in its start group, and goes back as it came" do
      graph = graph_of(two_starts())

      assert [
               %{id: "trigger", type: "trigger", container: "collect", label: "By hand"},
               %{id: "trigger_2", type: "trigger", container: "refunds", label: "Webhook"}
               | _steps
             ] = graph.nodes

      assert %{"max_run_seconds" => nil} = Graph.get(graph, "trigger").data
      refute Map.has_key?(Graph.get(graph, "trigger_2").data, "max_run_seconds")
      refute Map.has_key?(graph.meta["draft"], "triggers")

      draft = Document.to_draft(Graph.dump(graph))

      assert draft["triggers"] == [
               %{"type" => "manual"},
               %{"type" => "webhook", "key" => "trigger_2", "group" => "refunds"}
             ]

      assert Enum.map(draft["steps"], & &1["id"]) == ["fetch", "approve", "pause"]

      assert Document.start_names(Graph.dump(graph)) == [
               {"trigger", "Collect"},
               {"trigger_2", "Refunds"}
             ]
    end

    test "a start whose group is not in the draft opens in a group of its own" do
      draft =
        Map.put(two_starts(), "triggers", [
          %{"type" => "manual"},
          %{"type" => "manual", "key" => "trigger_2", "group" => "gone"}
        ])

      graph = graph_of(draft)
      assert %{container: "gone"} = Graph.get(graph, "trigger_2")
      assert %{label: "Start"} = Graph.get(graph, "gone")
    end

    test "only the Step tab removes a start, the main one never; no trigger moves" do
      plain = two_starts() |> graph_of() |> Graph.dump()
      remove = %{kind: :remove_node, id: "trigger_2"}

      assert {:error, said} = Document.check(remove, plain, %{})
      assert said =~ "Remove a start from its Step tab."
      assert :ok = Document.check(remove, plain, %{params: %{"remove_start" => "trigger_2"}})

      assert {:error, _main} =
               Document.check(
                 %{kind: :remove_node, id: "trigger"},
                 plain,
                 %{params: %{"remove_start" => "trigger"}}
               )

      assert {:error, _moved} =
               Document.check(
                 %{kind: :move_node, id: "trigger_2", container: "collect"},
                 plain,
                 %{}
               )

      assert {:error, kept} =
               Document.check(%{kind: :remove_container, id: "refunds"}, plain, %{})

      assert kept =~ "Move its step"

      assert {:error, first} =
               Document.check(
                 %{kind: :move_node, id: "fetch", container: "refunds", index: 0},
                 plain,
                 %{}
               )

      assert first =~ "The trigger stays first"
    end

    test "Add another start is one batch of ops, refused at the site's cap" do
      plain = two_starts() |> graph_of() |> Graph.dump()

      assert {:ops, [group, trigger], "Added a start"} =
               Document.new_node(%{start: true}, plain, %{})

      assert %{"kind" => "add_container", "item" => %{"id" => "start_3", "label" => "Start 3"}} =
               group

      assert %{"kind" => "add_node", "container" => "start_3", "item" => %{"id" => "trigger_3"}} =
               trigger

      assert group["item"]["y"] > 400

      full =
        Enum.reduce(3..MishkaAutomation.Settings.Defaults.max_starts(nil), plain, fn n, plain ->
          node =
            MishkaAutomationWeb.Builder.TriggerPart.node(
              "trigger_#{n}",
              %{"type" => "manual"},
              "refunds"
            )

          %{plain | nodes: plain.nodes ++ [node]}
        end)

      assert {:error, said} = Document.new_node(%{start: true}, full, %{})
      assert unmarked(said) =~ "This site allows"
    end

    test "a trigger's problem is pinned on its own node" do
      plain = two_starts() |> graph_of() |> Graph.dump()

      assert [%{node: "trigger_2"}] =
               MishkaAutomationWeb.Builder.Audit.pinned(
                 [%{"message" => "\"Start 2\" has no step to start at.", "trigger" => 2}],
                 plain
               )
    end
  end

  test "a pipe's route set by hand is saved with it and opens again, and a pipe without one has none",
       ctx do
    {:ok, %{document: graph}} = Document.load(ctx(ctx))
    route = %{"from" => "bottom", "to" => "top", "bend" => 24}

    {:ok, op} = Op.build(%{kind: :set_data, id: "p1", path: ["route"], value: route})
    {:ok, graph} = Op.apply_to(op, graph)

    assert {:ok, _saved} = Document.save(Graph.dump(graph), ctx(ctx))
    assert {:ok, %{document: again}} = Document.load(ctx(ctx))

    assert [%{data: %{"route" => ^route}}, %{data: other}] = again.edges
    assert other["route"] == nil
    assert [%{"route" => ^route}, second] = Document.to_draft(again)["pipes"]
    refute Map.has_key?(second, "route")
  end

  test "the trigger is its own part: first in the first group, never a step, set from the library",
       ctx do
    {:ok, %{document: graph}} = Document.load(ctx(ctx))
    plain = Graph.dump(graph)

    assert {:ops, ops, _label} = Document.new_node(%{trigger: "schedule"}, plain, ctx(ctx))

    {:ok, graph} =
      Enum.reduce(ops, {:ok, graph}, fn op, {:ok, graph} ->
        {:ok, op} = MishkaCmsBuilder.Graph.Op.build(op)

        case MishkaCmsBuilder.Graph.Op.apply_to(op, graph) do
          {:ok, graph} -> {:ok, graph}
          {:ok, graph, _id} -> {:ok, graph}
        end
      end)

    assert %{label: "Schedule"} = Graph.get(graph, "trigger")

    draft = Document.to_draft(Graph.dump(graph))
    assert draft["triggers"] == [%{"type" => "schedule"}]
    refute Enum.any?(draft["steps"], &(&1["id"] == "trigger"))

    assert {:error, _} = Document.check(%{kind: :remove_node, id: "trigger"}, plain, ctx(ctx))

    assert {:error, _} =
             Document.check(
               %{kind: :move_node, id: "trigger", container: "decide"},
               plain,
               ctx(ctx)
             )

    assert {:error, _} =
             Document.check(%{kind: :remove_container, id: "collect"}, plain, ctx(ctx))

    assert {:error, _} = Document.new_node(%{trigger: "carrier_pigeon"}, plain, ctx(ctx))
  end

  test "the workflow's own run limit is set beside its trigger and saved into its limits", ctx do
    {:ok, %{document: graph}} = Document.load(ctx(ctx))
    assert MishkaAutomationWeb.Builder.TriggerPart.run_limit(Graph.get(graph, "trigger")) == nil

    [op] =
      MishkaAutomation.Builder.Typed.ops(
        MishkaAutomation.Builder.RunLimit,
        "trigger",
        %{"max_run_seconds" => "600"},
        %{}
      )

    {:ok, op} = MishkaCmsBuilder.Graph.Op.build(op)
    {:ok, graph} = MishkaCmsBuilder.Graph.Op.apply_to(op, graph)
    assert Document.to_draft(Graph.dump(graph))["limits"]["max_run_seconds"] == 600

    [clear] =
      MishkaAutomation.Builder.Typed.ops(
        MishkaAutomation.Builder.RunLimit,
        "trigger",
        %{"max_run_seconds" => ""},
        %{}
      )

    {:ok, clear} = MishkaCmsBuilder.Graph.Op.build(clear)
    {:ok, graph} = MishkaCmsBuilder.Graph.Op.apply_to(clear, graph)

    assert Map.fetch(Document.to_draft(Graph.dump(graph))["limits"], "max_run_seconds") ==
             {:ok, nil}
  end

  test "a step in no group opens in a group Start, and unplaced groups are laid out", ctx do
    draft = %{"steps" => [%{"id" => "a", "type" => "delay", "name" => "Wait"}]}

    {:ok, _saved} =
      MishkaAutomation.save_draft(ctx.workflow, draft, actor: ctx.admin, tenant: ctx.site.id)

    {:ok, %{document: graph}} = Document.load(ctx(ctx))
    assert [%{id: "start", label: "Start"}] = graph.containers
    assert [%{id: "trigger", container: "start"}, %{id: "a", container: "start"}] = graph.nodes
  end

  test "a draft the builder saved keeps its places on load, even groups stacked at the corner",
       ctx do
    stacked = %{
      "groups" => [
        %{"key" => "a", "name" => "A", "x" => 8, "y" => 8},
        %{"key" => "b", "name" => "B", "x" => 8, "y" => 8}
      ],
      "pipes" => [%{"from" => "a", "to" => "b"}]
    }

    save = &MishkaAutomation.save_draft(ctx.workflow, &1, actor: ctx.admin, tenant: ctx.site.id)

    {:ok, _saved} = save.(stacked)
    {:ok, %{document: tidied}} = Document.load(ctx(ctx))
    assert Graph.get(tidied, "b").x > 8

    {:ok, _saved} = save.(Map.put(stacked, "metadata", %{"placed" => true}))
    {:ok, %{document: kept}} = Document.load(ctx(ctx))
    assert Enum.map(kept.containers, &{&1.x, &1.y}) == [{8, 8}, {8, 8}]
  end

  test "a group inside a group opens at its place among its parent's steps and saves it back" do
    draft = %{
      "triggers" => [%{"type" => "manual"}],
      "groups" => [
        %{"key" => "main", "name" => "Main"},
        %{"key" => "share", "name" => "Share", "parent" => "main", "place" => 1},
        %{"key" => "tail", "name" => "Tail", "parent" => "main"}
      ],
      "steps" =>
        for(
          {id, group} <- [{"first", "main"}, {"last", "main"}, {"a", "share"}],
          do: %{"id" => id, "group" => group, "type" => "delay", "name" => id}
        )
    }

    {:ok, graph} = Graph.builder(Document.to_graph(draft))

    assert graph |> Graph.members("main") |> Enum.map(& &1.id) ==
             ~w(trigger first share last tail)

    {:ok, op} = Op.build(%{kind: :add_node, container: "main", index: 5, item: %{id: "log"}})
    {:ok, graph, "log"} = Op.apply_to(op, graph)
    places = Map.new(Document.to_draft(graph)["groups"], &{&1["key"], &1["place"]})

    assert places == %{"main" => nil, "share" => 1, "tail" => 2}
  end

  test "a draft read back from the graph says the builder placed it, and keeps its metadata",
       ctx do
    {:ok, %{document: graph}} = Document.load(ctx(ctx))
    graph = %{graph | meta: put_in(graph.meta, ["draft", "metadata"], %{"owner" => "ops"})}

    assert Document.to_draft(graph)["metadata"] == %{
             "owner" => "ops",
             "placed" => true,
             "pipe_ids" => ["p1", "p2"]
           }
  end

  test "a pipe keeps its id for the whole session and across a save", ctx do
    {:ok, %{document: graph}} = Document.load(ctx(ctx))
    assert Enum.map(graph.edges, & &1.id) == ["p1", "p2"]

    graph = %{
      graph
      | edges:
          tl(graph.edges) ++
            [
              %Graph.Edge{
                id: "e7",
                from: "collect",
                to: "decide",
                tone: :ok,
                data: %{"kind" => "condition"}
              }
            ]
    }

    assert {:ok, _saved} = Document.save(Graph.dump(graph), ctx(ctx))

    {:ok, %{document: reloaded}} = Document.load(ctx(ctx))
    assert [%{id: "p2", label: "Redo, at most 2 runs"}, %{id: "e7", tone: :ok}] = reloaded.edges
  end

  test "a pipe's problem is pinned on the edge at its place, whatever its id", ctx do
    {:ok, %{document: graph}} = Document.load(ctx(ctx))

    unanswered = %Graph.Edge{
      id: "e9",
      from: "collect",
      to: "decide",
      data: %{"condition" => %{"value" => "steps.fetch.output.ok", "is" => "eq"}}
    }

    plain = Graph.dump(%{graph | edges: tl(graph.edges) ++ [unanswered]})

    assert Enum.any?(
             Document.problems(plain, %{}),
             &(&1[:edge] == "e9" and &1.message =~ "compared with")
           )
  end

  test "a step's own setting left out is pinned on it, its sentence left to the row that names it",
       ctx do
    {:ok, %{document: graph}} = Document.load(ctx(ctx))

    nodes =
      Enum.map(graph.nodes, fn
        %{id: "fetch"} = node -> %{node | data: Map.put(node.data, "settings", %{})}
        node -> node
      end)

    assert [%{node: "fetch", rule: "step_setting", message: "Address is required."}] =
             graph
             |> Map.put(:nodes, nodes)
             |> Graph.dump()
             |> Document.problems(%{})
             |> Enum.filter(&(&1.level == :error))
  end

  test "the Audit answers the document's problems: one list, from Builder.Audit", ctx do
    {:ok, %{document: graph}} = Document.load(ctx(ctx))
    nodes = Enum.reject(graph.nodes, &(&1.id == "fetch"))
    plain = Graph.dump(%{graph | nodes: nodes})

    assert [_one | _rest] = found = MishkaAutomationWeb.Builder.Audit.findings(plain, %{})
    assert Document.problems(plain, %{}) == found
  end

  test "a group with no steps yet is pinned on the group, not on the pipe that leaves it", ctx do
    {:ok, %{document: graph}} = Document.load(ctx(ctx))
    nodes = Enum.reject(graph.nodes, &(&1.id == "approve"))

    found =
      Document.problems(Graph.dump(%{graph | nodes: nodes}), %{})
      |> Enum.filter(&(&1.rule == "empty_group"))

    assert [%{container: "decide"} = problem] = found
    refute Map.has_key?(problem, :edge)
  end

  test "a group stored past the stage's edge opens inside it", ctx do
    draft = put_in(@draft, ["groups", Access.at(0), "x"], -120)

    {:ok, _saved} =
      MishkaAutomation.save_draft(ctx.workflow, draft, actor: ctx.admin, tenant: ctx.site.id)

    {:ok, %{document: graph}} = Document.load(ctx(ctx))
    assert %{x: 8, y: 40} = Graph.get(graph, "collect")
  end

  test "a group whose key is a step's id opens under a free key, its steps and pipes with it",
       ctx do
    draft =
      @draft
      |> put_in(["groups", Access.at(0), "key"], "fetch")
      |> put_in(["steps", Access.at(0), "group"], "fetch")
      |> put_in(["pipes", Access.at(0), "from"], "fetch")
      |> put_in(["pipes", Access.at(1), "to"], "fetch")

    {:ok, _saved} =
      MishkaAutomation.save_draft(ctx.workflow, draft, actor: ctx.admin, tenant: ctx.site.id)

    assert {:ok, %{document: graph}} = Document.load(ctx(ctx))
    assert %{id: "fetch_group", label: "Collect"} = Graph.get(graph, "fetch_group")
    assert %{container: "fetch_group"} = Graph.get(graph, "fetch")
    assert %{container: "fetch_group"} = Graph.get(graph, "trigger")

    assert [%{from: "fetch_group", to: "decide"}, %{from: "decide", to: "fetch_group"}] =
             graph.edges

    assert Document.to_draft(Graph.dump(graph))["groups"] |> hd() |> Map.get("key") ==
             "fetch_group"
  end

  test "a draft whose ids clash another way opens nothing and says why", ctx do
    draft = put_in(@draft, ["steps", Access.at(0), "id"], "trigger")

    {:ok, _saved} =
      MishkaAutomation.save_draft(ctx.workflow, draft, actor: ctx.admin, tenant: ctx.site.id)

    assert {:error, message} = Document.load(ctx(ctx))
    assert message =~ "two parts with the same name"
  end

  test "save writes the draft as the actor and pins what is wrong", ctx do
    {:ok, %{document: graph}} = Document.load(ctx(ctx))
    [trigger, fetch | rest] = graph.nodes

    graph = %{
      graph
      | nodes: [trigger, %{fetch | data: Map.put(fetch.data, "settings", %{})} | rest]
    }

    assert {:ok, %{problems: problems}} = Document.save(Graph.dump(graph), ctx(ctx))

    assert %{message: said} = Enum.find(problems, &(&1[:node] == "fetch"))
    assert unmarked(said) == "Fetch the page: Address is required."

    reloaded = Ash.get!(Workflow, ctx.workflow.id, actor: ctx.admin, tenant: ctx.site.id)
    assert reloaded.draft["steps"] |> hd() |> Map.get("settings") == %{}
  end

  test "another site's admin opens nothing and saves nothing", ctx do
    assert {:error, {refused, "/admin/dashboard/automation/workflows"} = closed} =
             Document.load(%{actor: ctx.stranger, id: ctx.workflow.id})

    assert refused =~ "not one you may open"
    refute refused =~ "deleted"
    assert {:error, ^closed} = Document.load(%{actor: ctx.stranger, id: Ash.UUID.generate()})

    viewer = create_user_with_permissions!([@area], site_id: ctx.site.id)

    MishkaAutomation.add_member!(
      %{project_id: ctx.workflow.project_id, user_id: viewer.id, role: :viewer},
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    assert {:error, {said, back}} = Document.load(%{actor: viewer, id: ctx.workflow.id})
    assert said =~ "can see this workflow but not change it"
    assert back == MishkaAutomationWeb.Routes.workflow_path(ctx.workflow.id)

    {:ok, %{document: graph}} = Document.load(ctx(ctx))

    assert {:error, _reason} =
             Document.save(Graph.dump(graph), %{actor: ctx.stranger, id: ctx.workflow.id})
  end

  describe "check/3, #33's rules on a change" do
    setup ctx do
      {:ok, %{document: graph}} = Document.load(ctx(ctx))
      %{plain: Graph.dump(graph)}
    end

    test "a group with steps is not removed", %{plain: plain} do
      assert {:error, message} =
               Document.check(%{kind: :remove_container, id: "collect"}, plain, %{})

      assert message =~ "Move its step to another group first"
    end

    test "a pipe to its own group must be a loop", %{plain: plain} do
      plain_pipe = %{kind: :add_edge, item: %{"from" => "decide", "to" => "decide"}}
      assert {:error, message} = Document.check(plain_pipe, plain, %{})
      assert message =~ "For the same group, add a loop."

      loop = put_in(plain_pipe, [:item, "max_visits"], 2)
      assert :ok = Document.check(loop, plain, %{})
    end

    test "a loop's cap stays under the app's ceiling", %{plain: plain} do
      loop = Enum.find(plain.edges, &(&1.from == "decide" and &1.to == "collect"))
      op = %{kind: :set_edge, id: loop.id, item: %{"max_visits" => 50}}
      assert {:error, message} = Document.check(op, plain, %{})
      assert message =~ "from 2 to"
    end

    test "a second pipe between two groups a pipe already joins is refused", %{plain: plain} do
      op = %{kind: :add_edge, item: %{"from" => "decide", "to" => "collect", "max_visits" => 2}}
      assert {:error, message} = Document.check(op, plain, %{})
      assert message =~ "These groups already have a pipe."
    end

    test "the trigger stays first in its group: no step goes before it", %{plain: plain} do
      %{container: start} = Enum.find(plain.nodes, &(&1.id == "trigger"))
      [step | _rest] = Enum.reject(plain.nodes, &(&1.id == "trigger"))

      assert {:error, message} =
               Document.check(
                 %{kind: :move_node, id: step.id, container: start, index: 0},
                 plain,
                 %{}
               )

      assert message =~ "The trigger stays first"

      assert :ok =
               Document.check(
                 %{kind: :move_node, id: step.id, container: start, index: 1},
                 plain,
                 %{}
               )
    end

    test "names have #33's lengths", %{plain: plain} do
      long = String.duplicate("a", 25)

      assert {:error, _} =
               Document.check(%{kind: :rename, id: "collect", label: long}, plain, %{})

      assert :ok = Document.check(%{kind: :rename, id: "fetch", label: long}, plain, %{})
      assert {:error, _} = Document.check(%{kind: :rename, id: "fetch", label: " "}, plain, %{})
    end
  end

  describe "Lua, written only with the script permission" do
    setup ctx do
      editor = create_user_with_permissions!([@area], site_id: ctx.site.id)

      MishkaAutomation.add_member!(
        %{project_id: ctx.workflow.project_id, user_id: editor.id, role: :editor},
        actor: ctx.admin,
        tenant: ctx.site.id
      )

      {:ok, %{document: graph}} = Document.load(ctx(ctx))
      %{editor: editor, graph: graph, plain: Graph.dump(graph)}
    end

    defp lua_node(id, code),
      do: %{
        "id" => id,
        "type" => "script.lua",
        "label" => "Lua",
        "data" => %{"settings" => %{"code" => code}}
      }

    test "a save the workflow refuses says the rule's sentence, never \"Validation failed\"",
         %{graph: graph, editor: editor, workflow: workflow} do
      {:ok, op} = Op.build(%{kind: :add_node, container: "collect", item: lua_node("lua", "")})
      {:ok, with_lua, _focus} = Op.apply_to(op, graph)

      assert {:error, sentence} =
               Document.save(Graph.dump(with_lua), %{actor: editor, id: workflow.id})

      assert sentence == ScriptWriter.refusal()
      refute sentence =~ "Validation failed"
    end

    test "check/3 refuses a new script, a changed one or a Lua join to a person without it",
         %{plain: plain, graph: graph, editor: editor} do
      refused = {:error, ScriptWriter.refusal()}
      ctx = %{actor: editor}
      add = %{kind: :add_node, container: "collect", item: lua_node("lua", "return 1")}

      assert Document.check(add, plain, ctx) == refused
      assert Document.check(add, plain, %{}) == refused

      {:ok, op} = Op.build(add)
      {:ok, with_lua, _focus} = Op.apply_to(op, graph)
      lua = Graph.dump(with_lua)
      code = %{kind: :set_data, id: "lua", path: ["settings", "code"], value: "return 2"}

      assert Document.check(code, lua, ctx) == refused
      assert Document.check(%{code | value: "return 1"}, lua, ctx) == :ok

      assert Document.check(%{code | path: ["settings", "time_limit_ms"], value: 9}, lua, ctx) ==
               :ok

      join = %{kind: :set_data, id: "decide", path: ["rules"], value: %{"join" => "script"}}
      assert Document.check(join, plain, ctx) == refused

      assert Document.check(%{kind: :replace, graph: with_lua}, plain, ctx) == refused
      assert Document.check(%{kind: :replace, graph: with_lua}, lua, ctx) == :ok

      assert Document.check(
               %{kind: :replace, graph: with_lua},
               plain,
               Map.put(ctx, :catch_up, false)
             ) == refused

      group = %{
        kind: :add_container,
        item: %{
          "id" => "gate",
          "label" => "Gate",
          "data" => %{"rules" => %{"join" => "script", "join_options" => %{"expression" => "ok"}}}
        }
      }

      assert Document.check(group, plain, ctx) == refused
    end

    test "check/3 refuses a Lua loop's new or changed expression to a person without it, " <>
           "not its rounds",
         %{plain: plain, editor: editor, admin: admin} do
      refused = {:error, ScriptWriter.refusal()}
      ctx = %{actor: editor}
      loop = Enum.find(plain.edges, &(&1.from == "decide"))
      script = %{kind: :set_data, id: loop.id, path: ["script"], value: "round < 1"}

      assert Document.check(script, plain, ctx) == refused
      assert Document.check(script, plain, %{actor: admin}) == :ok

      edges =
        Enum.map(plain.edges, fn
          %{id: id} = edge when id == loop.id ->
            %{edge | data: Map.put(edge.data || %{}, "script", "round < 1")}

          edge ->
            edge
        end)

      lua = %{plain | edges: edges}

      assert Document.check(%{script | value: "round < 2"}, lua, ctx) == refused
      assert Document.check(%{script | value: "round < 1"}, lua, ctx) == :ok
      assert Document.check(%{script | path: ["at_cap"], value: "fail"}, lua, ctx) == :ok
      assert Document.check(%{script | value: nil}, lua, ctx) == :ok

      add = %{
        kind: :add_edge,
        item: %{
          "from" => "collect",
          "to" => "collect",
          "max_visits" => 2,
          "data" => %{"kind" => "script_loop", "script" => "true"}
        }
      }

      assert Document.check(add, plain, ctx) == refused
    end

    test "check/3 lets a catch-up bring in a script someone else saved, to a person without it, " <>
           "while the workflow still refuses that person's own script",
         %{plain: plain, graph: graph, editor: editor, workflow: workflow} do
      add = %{kind: :add_node, container: "collect", item: lua_node("lua", "return 1")}
      {:ok, op} = Op.build(add)
      {:ok, with_lua, _focus} = Op.apply_to(op, graph)
      caught_up = %{actor: editor, catch_up: true}

      assert Document.check(%{kind: :replace, graph: Graph.dump(with_lua)}, plain, caught_up) ==
               :ok

      assert {:error, sentence} =
               Document.save(Graph.dump(with_lua), %{actor: editor, id: workflow.id})

      assert sentence == ScriptWriter.refusal()
    end

    test "a save adding a second Lua loop between the same groups is refused to a person without it",
         %{plain: plain, editor: editor, admin: admin, workflow: workflow} do
      loop = Enum.find(plain.edges, &(&1.from == "decide"))
      scripted = %{loop | data: Map.put(loop.data || %{}, "script", "round < 1")}

      held = %{
        plain
        | edges: Enum.map(plain.edges, &if(&1.id == loop.id, do: scripted, else: &1))
      }

      assert {:ok, %{stamp: stamp}} = Document.save(held, %{actor: admin, id: workflow.id})

      added = %{scripted | id: "p9", data: Map.put(scripted.data, "script", "os.time() > 0")}
      twice = %{held | edges: [added | held.edges]}

      assert {:error, sentence} =
               Document.save(twice, %{actor: editor, id: workflow.id, stamp: stamp})

      assert sentence == ScriptWriter.refusal()

      assert Document.check(%{kind: :replace, graph: twice}, held, %{actor: editor}) ==
               {:error, ScriptWriter.refusal()}
    end

    test "check/3 lets the same person move or remove a script, and a writer write one",
         %{plain: plain, graph: graph, editor: editor, admin: admin} do
      add = %{kind: :add_node, container: "collect", item: lua_node("lua", "return 1")}
      {:ok, op} = Op.build(add)
      {:ok, with_lua, _focus} = Op.apply_to(op, graph)
      lua = Graph.dump(with_lua)

      for op <- [
            %{kind: :move_node, id: "lua", container: "decide", index: 1},
            %{kind: :remove_node, id: "lua"},
            %{kind: :rename, id: "lua", label: "Count"}
          ],
          do: assert(Document.check(op, lua, %{actor: editor}) == :ok)

      assert Document.check(add, plain, %{actor: admin}) == :ok

      code = %{kind: :set_data, id: "lua", path: ["settings", "code"], value: "return 2"}
      assert Document.check(code, lua, %{actor: admin}) == :ok
    end
  end

  describe "new_edge/4, a line dragged between groups" do
    setup ctx do
      {:ok, %{document: graph}} = Document.load(ctx(ctx))

      groups =
        graph.containers ++
          [
            %Graph.Container{id: "publish", label: "Publish", x: 760, y: 40},
            %Graph.Container{id: "inner", label: "Inner", parent: "publish", x: 0, y: 0}
          ]

      %{plain: Graph.dump(%{graph | containers: groups, edges: [hd(graph.edges)]})}
    end

    test "forwards it is a plain pipe", %{plain: plain} do
      assert {:ok, %{"from" => "decide", "to" => "publish", "tone" => "plain"} = pipe} =
               Document.new_edge("decide", "publish", plain, %{})

      assert :ok = Document.check(%{kind: :add_edge, item: pipe}, plain, %{})
    end

    test "back to a group the run has passed it opens the loop form", %{plain: plain} do
      assert {:window, MishkaAutomationWeb.Builder.FormWindow.AddLoop} =
               Document.new_edge("decide", "collect", plain, %{})
    end

    test "to its own group, or to a group inside a group, it is refused", %{plain: plain} do
      assert {:error, same} = Document.new_edge("decide", "decide", plain, %{})
      assert same =~ "For the same group, add a loop."

      assert {:error, inside} = Document.new_edge("decide", "inner", plain, %{})
      assert inside =~ "A group inside a group has no pipes"

      op = %{kind: :add_edge, item: %{"from" => "inner", "to" => "decide"}}
      assert {:error, ^inside} = Document.check(op, plain, %{})
    end

    test "between two groups a pipe already joins that way, it is refused", %{plain: plain} do
      [%{"from" => from, "to" => to}] =
        plain.edges |> Enum.map(&Map.new(&1, fn {k, v} -> {to_string(k), v} end))

      assert {:error, said} = Document.new_edge(from, to, plain, %{})
      assert said =~ "already have a pipe"
    end
  end

  describe "a line dragged from one trigger's line into another's" do
    # Line A is a1 → a2 from the main trigger, line B is b1 → b2 from a webhook; `pipes` are
    # added after them.
    defp two_lines(pipes) do
      keys = ~w(a1 a2 b1 b2)

      {:ok, graph} =
        %{
          "meta" => %{"name" => "Two lines"},
          "triggers" => [
            %{"type" => "manual"},
            %{"type" => "webhook", "key" => "refund", "group" => "b1"}
          ],
          "groups" =>
            keys
            |> Enum.with_index()
            |> Enum.map(fn {key, n} ->
              %{"key" => key, "name" => key, "x" => 40 + n * 360, "y" => 40}
            end),
          "steps" =>
            Enum.map(
              keys,
              &%{
                "id" => &1 <> "_step",
                "group" => &1,
                "type" => "delay",
                "name" => &1,
                "settings" => %{"seconds" => 60}
              }
            ),
          "pipes" => [%{"from" => "a1", "to" => "a2"}, %{"from" => "b1", "to" => "b2"}] ++ pipes,
          "metadata" => %{"pipe_ids" => Enum.map(1..(2 + length(pipes)), &"p#{&1}")}
        }
        |> Document.to_graph()
        |> Graph.builder()

      Graph.dump(graph)
    end

    test "is a pipe that joins another line, offered as that kind only" do
      plain = two_lines([])

      assert {:ok, %{"data" => %{"kind" => "meet"}, "label" => "Joins a2"} = pipe} =
               Document.new_edge("b2", "a2", plain, %{})

      assert :ok = Document.check(%{kind: :add_edge, item: pipe}, plain, %{})

      joined = two_lines([%{"from" => "b2", "to" => "a2", "kind" => "meet"}])

      assert Enum.map(Document.pipe_kinds(joined, "p3"), &MishkaAutomation.Plugins.key/1) ==
               ["meet"]

      assert {:error, said} = Document.convert(joined, "p3", "always", %{})
      assert unmarked(said) =~ "stays a pipe that joins another line"

      assert {:error, said} = Document.convert(plain, "p1", "meet", %{})
      assert unmarked(said) =~ "Only a pipe from one trigger's line"
    end

    test "names the group it enters on its badge, from the stored draft and from the live graph" do
      joined = two_lines([%{"from" => "b2", "to" => "a2", "kind" => "meet"}])
      meet = Enum.find(joined.edges, &(&1.id == "p3"))

      assert unmarked(meet.label) == "Joins a2"
      assert unmarked(meet.data["target"]) == "a2"
      assert unmarked(Document.pipe_ctx(joined, "p3").target) == "a2"

      assert unmarked(Document.pipe_words(%{"kind" => "meet"}, Document.pipe_ctx(joined, "p3"))) ==
               "Joins a2"

      assert unmarked(Document.pipe_words(%{"kind" => "meet"}, %{})) == "Joins another line"

      plain = Enum.find(joined.edges, &(&1.id == "p1"))
      assert plain.data["target"] == nil
    end

    test "cuts a long group's name to fit and keeps the whole words for the badge's title" do
      name = "Check the request and tell the customer"
      assert unmarked(MishkaAutomation.PipeKind.Meet.words(name)) == "Joins " <> name

      cut = MishkaAutomation.PipeKind.Meet.badge(%{}, %{target: name})
      assert String.length(cut) == 28 and String.ends_with?(cut, "…")
    end

    test "a second one from the same line is refused, and one back into it would be a loop" do
      joined = two_lines([%{"from" => "b2", "to" => "a2", "kind" => "meet"}])

      assert {:error, said} = Document.new_edge("b1", "a1", joined, %{})
      assert said =~ "leaves to another line once"

      op = %{
        kind: :add_edge,
        item: %{"from" => "b1", "to" => "a1", "data" => %{"kind" => "meet"}}
      }

      assert {:error, ^said} = Document.check(op, joined, %{})

      assert {:window, MishkaAutomationWeb.Builder.FormWindow.AddLoop} =
               Document.new_edge("a2", "b1", joined, %{})
    end

    test "marks where it comes in, and nothing when that group is in no start's line" do
      joined = two_lines([%{"from" => "a2", "to" => "b2", "kind" => "meet"}])

      assert %{"b2_step" => [%{text: said, target: "a1"}]} = Document.marks(joined, %{})
      assert unmarked(said) == "a1 joins here"

      no_start = %{joined | nodes: Enum.reject(joined.nodes, &(&1.id == "refund"))}
      assert Document.marks(no_start, %{}) == %{}
    end

    test "leaves only from its line's last group, in the draft's words, and a re-route too" do
      last = "A line joins another line from its last group, and b1 has other pipes onwards."
      plain = two_lines([])

      assert {:error, said} = Document.new_edge("b1", "a2", plain, %{})
      assert unmarked(said) == last

      op = %{
        kind: :add_edge,
        item: %{"from" => "b1", "to" => "a2", "data" => %{"kind" => "meet"}}
      }

      assert {:error, said} = Document.check(op, plain, %{})
      assert unmarked(said) == last

      joined = two_lines([%{"from" => "b2", "to" => "a2", "kind" => "meet"}])
      reroute = %{kind: :set_edge, id: "p3", item: %{"from" => "b1"}}
      assert {:error, said} = Document.check(reroute, joined, %{})
      assert unmarked(said) == last
    end

    test "a group a line leaves from takes no other pipe onwards" do
      joined = two_lines([%{"from" => "b2", "to" => "a2", "kind" => "meet"}])
      b3 = %{id: "b3", label: "b3", parent: nil, x: 1600, y: 40}
      joined = %{joined | containers: joined.containers ++ [b3]}
      last = "A line joins another line from its last group, and b2 has other pipes onwards."

      assert {:error, said} = Document.new_edge("b2", "b3", joined, %{})
      assert unmarked(said) == last

      onward = %{kind: :add_edge, item: %{"from" => "b2", "to" => "b3"}}
      assert {:error, said} = Document.check(onward, joined, %{})
      assert unmarked(said) == last

      reroute = %{kind: :set_edge, id: "p2", item: %{"from" => "b2", "to" => "b3"}}
      assert {:error, said} = Document.check(reroute, joined, %{})
      assert unmarked(said) == last

      assert {:ok, _plain} = Document.new_edge("a2", "b3", joined, %{})
    end
  end

  test "a library entry makes a step with a free id", ctx do
    {:ok, %{document: graph}} = Document.load(ctx(ctx))
    plain = Graph.dump(graph)

    assert {:ok, %{"id" => "http", "type" => "http"}} =
             Document.new_node(%{type: "http", label: "HTTP request"}, %{plain | nodes: []}, %{})

    assert {:ok, %{"id" => "http_2"}} =
             Document.new_node(
               %{type: "http", label: "HTTP request"},
               plain_with(plain, "http"),
               %{}
             )

    assert {:error, _} = Document.new_node(%{type: "nope"}, plain, %{})
  end

  defp plain_with(plain, id), do: %{plain | nodes: [%{id: id} | plain.nodes]}

  test "a save is a span with its outcome", ctx do
    ref =
      watch_telemetry([
        [:mishka_cms, :automation_builder, :save, :stop]
      ])

    {:ok, %{document: graph}} = Document.load(ctx(ctx))
    id = ctx.workflow.id

    {:ok, _saved} = Document.save(Graph.dump(graph), ctx(ctx))

    assert_received {[:mishka_cms, :automation_builder, :save, :stop], ^ref, _measure,
                     %{workflow_id: ^id, outcome: :saved}}
  end

  describe "a key typed into a step's headers" do
    @keyed %{"url" => "https://example.com", "headers" => %{"Authorization" => "made-up-word"}}

    defp op!(op), do: op |> Op.build() |> elem(1)

    test "is refused by every op that would write it, an agent's too", ctx do
      {:ok, %{document: graph}} = Document.load(ctx(ctx))
      plain = Graph.dump(graph)
      fetch = Enum.find(plain.nodes, &(&1.id == "fetch"))
      with_key = put_in(fetch.data["settings"], @keyed)

      ops = [
        op!(%{"kind" => "set_data", "id" => "fetch", "path" => ["settings"], "value" => @keyed}),
        op!(%{
          "kind" => "set_data",
          "id" => "fetch",
          "path" => ["settings", "headers"],
          "value" => @keyed["headers"]
        }),
        op!(%{"kind" => "add_node", "item" => %{with_key | id: "fetch_2"}}),
        op!(%{
          "kind" => "replace",
          "graph" => %{plain | nodes: [with_key | List.delete(plain.nodes, fetch)]}
        })
      ]

      for op <- ops, more <- [%{}, %{agent: "assistant"}] do
        assert {:error, said} = Document.check(op, plain, Map.merge(ctx(ctx), more))
        assert unmarked(said) =~ ~s(The header "Authorization" carries a secret)
        refute said =~ "made-up-word"
      end
    end

    test "stays where a draft held it already, and the step is still edited", ctx do
      {:ok, %{document: graph}} = Document.load(ctx(ctx))

      held =
        put_in(
          Graph.dump(graph),
          [:nodes, Access.filter(&(&1.id == "fetch")), :data, "settings"],
          @keyed
        )

      op = &op!(%{"kind" => "set_data", "id" => "fetch", "path" => ["settings"], "value" => &1})

      assert :ok = Document.check(op.(%{@keyed | "url" => "https://example.org"}), held, ctx(ctx))

      other = put_in(@keyed["headers"]["Authorization"], "another-word")
      assert {:error, _said} = Document.check(op.(other), held, ctx(ctx))
    end
  end

  test "a header named like an atom the app knows stays text in the draft, with no problem",
       ctx do
    {:ok, %{document: graph}} = Document.load(ctx(ctx))
    _known = [:accept, :host]
    settings = %{"url" => "https://example.com", "headers" => %{"accept" => "text/plain"}}

    {:ok, op} =
      MishkaCmsBuilder.Graph.Op.build(%{
        "kind" => "set_data",
        "id" => "fetch",
        "path" => ["settings"],
        "value" => settings
      })

    {:ok, changed} = MishkaCmsBuilder.Graph.Op.apply_to(op, graph)

    for _twice <- 1..2 do
      fetch = Enum.find(Document.to_draft(changed)["steps"], &(&1["id"] == "fetch"))
      assert fetch["settings"]["headers"] == %{"accept" => "text/plain"}
      refute Enum.any?(Document.problems(changed, %{}), &(&1[:node] == "fetch"))
    end
  end

  test "a copied step keeps its type and data under the next free id, named a copy", ctx do
    {:ok, %{document: graph}} = Document.load(ctx(ctx))
    plain = Graph.dump(graph)
    fetch = Enum.find(plain.nodes, &(&1.id == "fetch"))

    assert {:ok, %{"id" => "fetch_2", "label" => "Fetch the page copy", "type" => "http"} = copy} =
             Document.new_node(Map.put(fetch, :copy_of, "fetch"), plain, %{})

    assert copy["data"]["settings"] == %{"url" => "https://example.com"}

    assert {:ok, %{"id" => "fetch_3"}} =
             Document.new_node(
               Map.put(fetch, :copy_of, "fetch_2"),
               plain_with(plain, "fetch_2"),
               %{}
             )

    assert Regex.match?(~r/^[a-z][a-z0-9_]*$/, copy["id"])

    trigger = Enum.find(plain.nodes, &(&1.id == "trigger"))

    assert {:error, sentence} =
             Document.new_node(Map.put(trigger, :copy_of, "trigger"), plain, %{})

    assert unmarked(sentence) =~ "Add another start"
  end

  describe "a start that stands alone" do
    defp from_start(pipes) do
      {:ok, graph} =
        %{
          "meta" => %{"name" => "Alone"},
          "triggers" => [%{"type" => "webhook"}],
          "groups" => for(key <- ~w(start check tell), do: %{"key" => key, "name" => key}),
          "steps" =>
            for key <- ~w(check tell) do
              %{
                "id" => key <> "_step",
                "group" => key,
                "type" => "delay",
                "name" => key,
                "settings" => %{"seconds" => 60}
              }
            end,
          "pipes" => pipes ++ [%{"from" => "check", "to" => "tell"}]
        }
        |> Document.to_graph()
        |> Graph.builder()

      Graph.dump(graph)
    end

    test "marks the step a run begins at, and leads to the start" do
      assert %{"check_step" => [%{text: "Starts here", target: "start"}]} =
               Document.marks(from_start([]), %{})
    end

    test "marks nothing once a pipe leaves it" do
      assert Document.marks(from_start([%{"from" => "start", "to" => "check"}]), %{}) == %{}
    end
  end
end
