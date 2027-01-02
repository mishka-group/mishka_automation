# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.AgentTest do
  @moduledoc """
  An agent in the workflow builder (#204, `MishkaAutomation.Builder.Agent`): it reads, changes,
  tries and takes back a workflow's draft through the builder's session only while a person has
  turned agents on; each op goes through the canvas form's own validation, a script holds to the
  same limits as a person's, no level or limit is loosened, and a whole draft keeps to the stamp
  the agent read.
  """
  # Editor sessions, holds and the builder's kinds are the node's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Builder.Agent
  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Workflow
  alias MishkaAutomationWeb.Builder.{Snapshot, WorkflowKind}
  alias MishkaCmsBuilder.{AgentAccess, AgentKindDocument, DocumentSession}
  alias MishkaCmsBuilder.Graph.{Layout, Scene}
  alias MishkaCmsBuilder.Graph.Layout.Place
  alias MishkaCmsBuilder.States.EditorSessionState

  @agent %{shared: %{hub: %{client_name: "Claude Code"}}}

  @draft %{
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [
      %{
        "id" => "wait",
        "group" => "main",
        "type" => "delay",
        "name" => "Wait",
        "settings" => %{"seconds" => 5}
      }
    ]
  }

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)

    workflow =
      create_workflow!(%{name: "Walk", project_id: project.id, draft: @draft},
        actor: admin,
        tenant: site.id
      )

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, %{resource_id: id}} when id == workflow.id, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{site: site, admin: admin, project: project, workflow: workflow}
  end

  defp on!(%{workflow: workflow, admin: admin}) do
    {:ok, _on} = AgentAccess.turn_on({:kind, WorkflowKind.key()}, workflow, admin)
    :ok
  end

  defp agent(action, args, actor, tenant) do
    Agent
    |> Ash.ActionInput.for_action(action, args, actor: actor, tenant: tenant, context: @agent)
    |> Ash.run_action()
  end

  defp apply!(ctx, ops, extra \\ %{}) do
    agent(
      :apply,
      Map.merge(%{id: ctx.workflow.id, label: "Agent's change", ops: ops}, extra),
      ctx.admin,
      ctx.site.id
    )
  end

  defp saved(workflow),
    do: Ash.get!(Workflow, workflow.id, action: :read_any, authorize?: false)

  defp step(workflow, id),
    do: Enum.find(saved(workflow).draft["steps"], &(&1["id"] == id))

  defp refusal({:error, error}), do: Exception.message(error)

  defp log(id, group) do
    %{
      "op" => "add_step",
      "group" => group,
      "type" => "flow.log",
      "id" => id,
      "settings" => %{"message" => "Hello"}
    }
  end

  describe "agents off" do
    test "every tool of the builder is refused with the sentence, and nothing changes", ctx do
      for {action, args} <- [
            {:read_graph, %{id: ctx.workflow.id}},
            {:apply,
             %{id: ctx.workflow.id, label: "x", ops: [%{"op" => "remove_step", "step" => "wait"}]}},
            {:read_problems, %{id: ctx.workflow.id}},
            {:rename, %{id: ctx.workflow.id, name: "Theirs"}},
            {:draft, %{id: ctx.workflow.id, draft: @draft, stamp: 0}}
          ] do
        assert {:error, %Ash.Error.Forbidden{} = error} =
                 agent(action, args, ctx.admin, ctx.site.id)

        assert Exception.message(error) =~ "Agents are off for this document", "#{action}"
      end

      assert step(ctx.workflow, "wait")
    end
  end

  describe "agents on" do
    setup :on!

    test "read_graph answers the draft, its stamp and the ops apply takes", ctx do
      assert {:ok, read} = agent(:read_graph, %{id: ctx.workflow.id}, ctx.admin, ctx.site.id)

      assert read.stamp == saved(ctx.workflow).draft_revision
      assert Enum.any?(read.document.nodes, &(&1.id == "wait"))
      assert %{needs: ["type"]} = Enum.find(read.ops, &(&1.op == "add_step"))

      assert %{setup: %{"mode" => modes}} = Enum.find(read.ops, &(&1.op == "add_group"))
      assert modes =~ "for_each"
      assert %{setup: %{"is" => compares}} = Enum.find(read.ops, &(&1.op == "add_pipe"))
      assert compares =~ "not_empty"
      assert %{fields: %{"type" => types}} = Enum.find(read.ops, &(&1.op == "set_inputs"))
      assert Enum.all?(~w(string integer select), &(types =~ &1))
      assert %{setup: %{"mode" => modes}} = Enum.find(read.ops, &(&1.op == "add_group"))
      assert modes =~ "for_each: Runs its steps once for each item of a list."
      assert modes =~ "steps.<group>__join.output"
    end

    test "read_graph tells a step and the trigger as the canvas draws them now, not as they were made",
         ctx do
      lines = fn document -> Map.new(document.nodes, &{&1.id, unmarked(to_string(&1.line))}) end

      drawn = fn ->
        {:ok, read} = agent(:read_graph, %{id: ctx.workflow.id}, ctx.admin, ctx.site.id)
        read.document
      end

      fetch = %{
        "op" => "add_step",
        "group" => "main",
        "type" => "http",
        "id" => "get",
        "name" => "Get"
      }

      assert {:ok, _landed} = apply!(ctx, [fetch])
      assert %{"get" => "new · not set up yet", "trigger" => "By hand"} = lines.(drawn.())

      ops = [
        %{"op" => "set_trigger", "type" => "schedule", "settings" => %{"cron" => "0 9 * * 1"}},
        %{"op" => "set_up_step", "step" => "get", "settings" => %{"url" => "https://example.com"}}
      ]

      assert {:ok, %{document: tried}} = apply!(ctx, ops, %{dry_run: true})
      assert {:ok, _landed} = apply!(ctx, ops)
      after_it = drawn.()

      assert %{"get" => "Call a web address", "trigger" => starts} = lines.(after_it)
      assert Enum.find(after_it.nodes, &(&1.id == "get")).type == "http"
      assert starts =~ "Monday"
      assert lines.(tried) == lines.(after_it)
      assert Enum.find(after_it.nodes, &(&1.id == "trigger")).icon == "clock"
    end

    test "the longest names read_graph tells are the ones apply takes", ctx do
      assert {:ok, %{ops: ops}} =
               agent(:read_graph, %{id: ctx.workflow.id}, ctx.admin, ctx.site.id)

      for %{op: op, name_most: most} <- ops,
          op in ~w(rename_step rename_group add_group add_step) do
        about = %{
          "rename_step" => %{"step" => "wait"},
          "rename_group" => %{"group" => "main"},
          "add_step" => %{"group" => "main", "type" => "delay", "settings" => %{"seconds" => 5}},
          "add_group" => %{}
        }

        sent = fn letters ->
          [Map.merge(%{"op" => op, "name" => String.duplicate("n", letters)}, about[op])]
        end

        assert {:ok, _fits} = apply!(ctx, sent.(most), %{dry_run: true})
        longer = apply!(ctx, sent.(most + 1), %{dry_run: true})
        # A new part's name is cut; one a person has read is not changed behind their back.
        assert elem(longer, 0) == if(op in ~w(add_step add_group), do: :ok, else: :error)
      end

      assert {:ok, _applied} =
               apply!(ctx, [%{"op" => "add_group", "name" => "Show all the translations"}])

      assert %{"name" => "Show all"} = List.last(saved(ctx.workflow).draft["groups"])
    end

    test "a step that ends by its labels is followed by a pipe of each label", ctx do
      ops = [
        %{
          "op" => "add_step",
          "group" => "main",
          "type" => "ai.classify",
          "id" => "sort",
          "name" => "Sort it",
          "settings" => %{
            "prompt" => "{{input.message}}",
            "labels" => [
              %{"key" => "order", "means" => "They buy."},
              %{"key" => "complaint", "means" => "They complain."}
            ]
          }
        },
        %{"op" => "add_group", "name" => "Tell", "id" => "tell"},
        %{"op" => "add_step", "type" => "delay", "group" => "tell"},
        %{
          "op" => "add_pipe",
          "from" => "main",
          "to" => "tell",
          "kind" => "success",
          "setup" => %{"on" => "complaint"}
        }
      ]

      assert {:ok, _landed} = apply!(ctx, ops)

      assert [%{"kind" => "success", "on" => "complaint"}] =
               saved(ctx.workflow).draft["pipes"]
    end

    test "add_pipe makes a pipe of the kind it names, and one the kind refuses lands nothing",
         ctx do
      group = %{"op" => "add_group", "name" => "After", "id" => "after"}
      pipe = %{"op" => "add_pipe", "from" => "main", "to" => "after"}

      assert {:error, refused} =
               apply!(ctx, [
                 group,
                 Map.merge(pipe, %{"kind" => "failure", "setup" => %{"on" => "no"}})
               ])

      assert Exception.message(refused) =~ "ops.1.pipe"
      assert saved(ctx.workflow).draft["pipes"] in [nil, []]

      assert {:ok, _landed} =
               apply!(ctx, [
                 group,
                 %{group | "name" => "Else", "id" => "else"},
                 Map.merge(pipe, %{"kind" => "always", "name" => "Go on"}),
                 Map.merge(pipe, %{
                   "to" => "else",
                   "kind" => "condition",
                   "setup" => %{
                     "value" => "steps.wait.output.at",
                     "is" => "not_empty"
                   }
                 })
               ])

      assert [%{"kind" => "always", "label" => "Go on"}, %{"kind" => "condition"} = rule] =
               saved(ctx.workflow).draft["pipes"]

      assert %{"is" => "not_empty"} = rule["condition"]
    end

    test "add_step then set_up_step in one call: one step, saved, the History names the agent",
         ctx do
      ops = [
        %{
          "op" => "add_step",
          "type" => "delay",
          "group" => "main",
          "id" => "pause",
          "name" => "Pause"
        },
        %{"op" => "set_up_step", "step" => "pause", "settings" => %{"seconds" => 30}}
      ]

      assert {:ok, %{saved: true, change_id: change_id}} = apply!(ctx, ops)
      assert %{"name" => "Pause", "settings" => %{"seconds" => 30}} = step(ctx.workflow, "pause")

      {:ok, session} = DocumentSession.resume(WorkflowKind.key(), ctx.workflow.id, ctx.admin.id)
      assert [%{id: ^change_id, agent: "Claude Code", label: "Agent's change"} | _] = session.past
    end

    test "a step that asks names nobody only where the workflow names its people", ctx do
      ask = %{
        "op" => "add_step",
        "type" => "approval",
        "group" => "main",
        "id" => "ask",
        "name" => "Ask",
        "settings" => %{"prompt" => "Go?"}
      }

      assert ctx |> apply!([ask]) |> refusal() =~ "ops.0.answered_by"

      cards = %{"cards" => %{"answered_by" => [ctx.admin.id]}}
      draft = Map.put(saved(ctx.workflow).draft, "metadata", cards)

      other =
        create_workflow!(%{project_id: ctx.project.id, name: "Asks", draft: draft}, opts(ctx))

      ctx = %{ctx | workflow: other}
      on!(ctx)

      assert {:ok, %{document: tried}} = apply!(ctx, [ask], %{dry_run: true})
      assert %{line: "Ask for approval"} = Enum.find(tried.nodes, &(&1.id == "ask"))
      assert {:ok, _landed} = apply!(ctx, [ask])
      assert %{"settings" => %{"prompt" => "Go?"} = settings} = step(other, "ask")
      assert settings["answered_by"] in [nil, []]

      again = %{"op" => "set_up_step", "step" => "ask", "settings" => %{"prompt" => "Sure?"}}
      assert {:ok, _landed} = apply!(ctx, [again])
      assert %{"settings" => %{"prompt" => "Sure?"}} = step(other, "ask")
    end

    test "a step's setup takes its checks beside its Guard, and says what is wrong with one",
         ctx do
      check = %{"check" => "rule.answer_shape", "options" => %{}, "when_fails" => "hold"}
      set_up = &%{"op" => "set_up_step", "step" => "wait", "setup" => &1}

      ops = [set_up.(%{"checks" => [check], "timeout_seconds" => 60})]
      assert {:ok, _landed} = apply!(ctx, ops)

      assert %{"checks" => [%{"check" => "rule.answer_shape"}], "timeout_seconds" => 60} =
               step(ctx.workflow, "wait")

      ghost = [set_up.(%{"checks" => [%{"check" => "rule.no_such"}]})]
      assert ctx |> apply!(ghost) |> refusal() =~ "rule.no_such"
    end

    test "a group it adds stands under the one that leads into it, and none is on another",
         ctx do
      steps =
        for n <- 1..4 do
          %{"op" => "add_step", "type" => "delay", "group" => "main", "id" => "wait_#{n}"}
        end

      ops =
        steps ++
          [
            %{"op" => "add_group", "name" => "Last", "id" => "last"},
            %{"op" => "add_group", "name" => "Yes", "id" => "yes"},
            %{"op" => "add_group", "name" => "No", "id" => "no"},
            %{"op" => "add_pipe", "from" => "yes", "to" => "last"},
            %{"op" => "add_pipe", "from" => "main", "to" => "yes"},
            %{"op" => "add_pipe", "from" => "main", "to" => "no", "kind" => "failure"}
          ] ++
          for(
            key <- ~w(last yes no),
            do: %{"op" => "add_step", "type" => "delay", "group" => key}
          )

      assert {:ok, _landed} = apply!(ctx, ops)
      {:ok, graph} = ctx.workflow |> saved() |> Map.fetch!(:draft) |> Snapshot.drawn(nil)
      boxes = Layout.boxes(graph, Scene.options(WorkflowKind))
      [main, yes, no, last] = Enum.map(~w(main yes no last), &boxes[&1])

      assert yes.y >= main.y + main.h and no.y == yes.y
      assert last.y >= yes.y + yes.h

      for a <- [main, yes, no, last], b <- [main, yes, no, last], a != b do
        assert Place.hits({a.x, a.y}, {a.w, a.h}, [b], 0) == []
      end
    end

    test "a group's id is one the draft keeps, so the ops after it find the group", ctx do
      long = "when_nobody_answers_in_a_day"

      assert ctx
             |> apply!([%{"op" => "add_group", "name" => "No answer", "id" => long}])
             |> refusal() =~ "at most 24 characters"

      name = "When nobody says a word"

      assert {:ok, _landed} = apply!(ctx, [%{"op" => "add_group", "name" => name}])
      assert %{"key" => key, "name" => ^name} = List.last(saved(ctx.workflow).draft["groups"])
      assert key == "when_nobody_says_a_w"
    end

    test "a group a person placed keeps its place when an agent adds others", ctx do
      group = &Map.merge(%{"key" => &1, "name" => &1}, &2)

      draft = %{
        @draft
        | "groups" => [
            group.("main", %{"x" => 900, "y" => 400}),
            group.("one", %{"x" => 40, "y" => 60})
          ]
      }

      workflow =
        create_workflow!(
          %{
            name: "Placed",
            project_id: ctx.project.id,
            draft: Map.put(draft, "metadata", %{"placed" => true})
          },
          actor: ctx.admin,
          tenant: ctx.site.id
        )

      on!(%{ctx | workflow: workflow})

      assert {:ok, _landed} =
               apply!(%{ctx | workflow: workflow}, [
                 %{"op" => "add_group", "name" => "Yes", "id" => "yes"},
                 %{"op" => "add_group", "name" => "No", "id" => "no"},
                 %{"op" => "add_pipe", "from" => "main", "to" => "yes"},
                 %{"op" => "add_pipe", "from" => "main", "to" => "no", "kind" => "failure"}
               ])

      assert [
               %{"key" => "main", "x" => 900, "y" => 400},
               %{"key" => "one", "x" => 40, "y" => 60},
               %{"key" => "yes", "x" => 900, "y" => y},
               %{"key" => "no", "x" => x, "y" => y}
             ] = saved(workflow).draft["groups"]

      assert y > 400 and x > 900
    end

    test "every refused op is told at once, and not one that only follows from another", ctx do
      refused =
        ctx
        |> apply!([
          %{"op" => "add_group", "name" => "Loop", "id" => "loop", "parent" => "main"},
          %{"op" => "add_step", "type" => "delay", "group" => "loop", "id" => "inner"},
          %{"op" => "set_up_step", "step" => "inner", "settings" => %{"seconds" => 5}},
          %{"op" => "add_group", "name" => "In", "id" => "in", "setup" => %{"parent" => "main"}},
          %{"op" => "add_pipe", "from" => "main", "to" => "in"},
          %{"op" => "rename_step", "step" => "ghost", "name" => "Ok"}
        ])
        |> refusal()

      assert refused =~ "ops.0.parent"
      assert refused =~ "add_group takes parent inside its setup"
      assert refused =~ "ops.4.to"
      assert refused =~ "in is inside main"
      assert refused =~ "ops.5.step"
      refute refused =~ "ops.1" or refused =~ "ops.2" or refused =~ "ops.3"
      assert [%{"key" => "main"}] = saved(ctx.workflow).draft["groups"]
    end

    test "a part goes after the one its op names, a loop inside a group too", ctx do
      log = fn id, more ->
        Map.merge(
          %{
            "op" => "add_step",
            "type" => "flow.log",
            "group" => "main",
            "id" => id,
            "settings" => %{"message" => "Hi"}
          },
          more
        )
      end

      assert {:ok, _applied} =
               apply!(ctx, [
                 log.("last", %{}),
                 log.("second", %{"after" => "wait"}),
                 %{
                   "op" => "add_group",
                   "id" => "each_one",
                   "setup" => %{
                     "mode" => "for_each",
                     "items" => "input.items",
                     "parent" => "main",
                     "after_in_parent" => "wait"
                   }
                 },
                 log.("inside", %{"group" => "each_one"}),
                 log.("third", %{"after" => "each_one"}),
                 %{"op" => "move_step", "step" => "wait", "group" => "main", "after" => "second"}
               ])

      draft = saved(ctx.workflow).draft

      assert %{"name" => "Each one", "place" => 0} =
               Enum.find(draft["groups"], &(&1["key"] == "each_one"))

      assert for(%{"group" => "main", "id" => id} <- draft["steps"], do: id) ==
               ~w(third second wait last)

      refused =
        refusal(
          apply!(ctx, [
            log.("lost", %{"after" => "inside"}),
            %{"op" => "add_group", "setup" => %{}},
            %{
              "op" => "set_up_group",
              "group" => "main",
              "setup" => %{"after_in_parent" => "wait"}
            }
          ])
        )

      assert refused =~ "inside is not a step or a group inside main"
      assert refused =~ "add_group needs name"
      assert refused =~ "after_in_parent is for a group inside another"
    end

    test "a pipe named by a step between others is told the step's group, by its last step it is the group's",
         ctx do
      last = %{
        "op" => "add_step",
        "type" => "flow.log",
        "group" => "main",
        "id" => "last",
        "settings" => %{"message" => "Hi"}
      }

      next = [
        last,
        %{"op" => "add_group", "id" => "next", "name" => "Next"},
        %{"op" => "add_step", "type" => "delay", "group" => "next"}
      ]

      pipe = %{"op" => "add_pipe", "to" => "next"}

      assert refusal(apply!(ctx, next ++ [Map.put(pipe, "from", "wait")])) =~
               "wait is a step: name its group, main"

      assert {:ok, _applied} = apply!(ctx, next ++ [Map.put(pipe, "from", "last")])
      assert [%{"from" => "main", "to" => "next"}] = saved(ctx.workflow).draft["pipes"]
    end

    test "a loop's list may be written as a text writes a path; what is no path is refused at once",
         ctx do
      loop = fn items ->
        [
          %{
            "op" => "add_group",
            "id" => "each",
            "setup" => %{"mode" => "for_each", "items" => items}
          }
        ]
      end

      assert refusal(apply!(ctx, loop.("the posts of the week"))) =~ "items is the path of a list"
      assert {:ok, _applied} = apply!(ctx, loop.("{{ steps.wait.output.list }}"))

      assert %{"rules" => %{"items" => "steps.wait.output.list"}} =
               Enum.find(saved(ctx.workflow).draft["groups"], &(&1["key"] == "each"))
    end

    test "set_inputs asks for a list, with what one item of it holds", ctx do
      ask = fn row -> [%{"op" => "set_inputs", "fields" => [row]}] end
      row = %{"name" => "pages", "label" => "Pages", "type" => "list", "required" => true}

      assert refusal(apply!(ctx, ask.(row))) =~ "A group or a list needs at least one field"

      one = %{"name" => "address", "label" => "Address", "type" => "string"}
      assert {:ok, _applied} = apply!(ctx, ask.(Map.put(row, "fields", [one])))

      assert %{"fields" => [%{"name" => "pages", "fields" => [%{"name" => "address"}]}]} =
               saved(ctx.workflow).draft["inputs"]

      assert {:ok, read} = agent(:read_graph, %{id: ctx.workflow.id}, ctx.admin, ctx.site.id)
      assert %{fields: %{"fields" => _said}} = Enum.find(read.ops, &(&1.op == "set_inputs"))
    end

    test "set_inputs asks for one of some choices, each a word or a value with its words", ctx do
      ask = fn row -> [%{"op" => "set_inputs", "fields" => [row]}] end
      row = %{"name" => "length", "type" => "select"}
      assert refusal(apply!(ctx, ask.(row))) =~ "at least one option"

      assert {:ok, _applied} = apply!(ctx, ask.(Map.put(row, "options", ["short"])))
      same = apply!(ctx, ask.(Map.put(row, "options", ["short"])))
      assert refusal(same) =~ "The draft is like that already"

      for options <- [
            ["short", "Very long"],
            [
              %{"value" => "short", "label" => "short"},
              %{"value" => "very_long", "label" => "Very long"}
            ]
          ],
          key <- ["options", "choices"] do
        row = Map.put(row, "label", "By #{key} #{is_map(hd(options))}")
        assert {:ok, _applied} = apply!(ctx, ask.(Map.put(row, key, options)))

        assert %{"fields" => [%{"options" => [%{"value" => "short"}, long]}]} =
                 saved(ctx.workflow).draft["inputs"]

        assert %{"value" => "very_long", "label" => "Very long"} = long
      end
    end

    test "a dry run stores nothing and answers the draft as it would be", ctx do
      revision = saved(ctx.workflow).draft_revision
      ops = [%{"op" => "rename_step", "step" => "wait", "name" => "Wait a bit"}]

      assert {:ok, %{dry_run: true, touched: %{changed: ["wait"]}}} =
               apply!(ctx, ops, %{dry_run: true})

      assert saved(ctx.workflow).draft_revision == revision
      assert step(ctx.workflow, "wait")["name"] == "Wait"
    end

    test "a bad op is refused by the canvas form's own validation, naming its place and field",
         ctx do
      long = String.duplicate("a", 41)

      assert refusal(apply!(ctx, [%{"op" => "rename_step", "step" => "wait", "name" => long}])) =~
               "ops.0.name"

      assert refusal(
               apply!(ctx, [
                 %{"op" => "rename_step", "step" => "wait", "name" => "Ok"},
                 %{"op" => "set_up_step", "step" => "wait", "settings" => %{"seconds" => "soon"}}
               ])
             ) =~ "ops.1.seconds"

      assert refusal(apply!(ctx, [%{"op" => "remove_step", "step" => "wait", "to" => "x"}])) =~
               "remove_step does not take to"

      assert refusal(apply!(ctx, [%{"op" => "move_step", "step" => "ghost", "group" => "main"}])) =~
               "There is no step ghost"

      assert step(ctx.workflow, "wait")["name"] == "Wait"
    end

    test "a call whose op is none, no word or left out is told the ops by name", ctx do
      for op <- [%{"op" => "fly"}, %{"op" => %{"name" => "add_step"}}, %{"step" => "wait"}] do
        said = ctx |> apply!([op]) |> refusal() |> MishkaCmsCore.Localized.unmark()

        assert said =~ "ops.0.op"
        assert said =~ "op is one of add_group, add_pipe, add_step"
        assert said =~ "set_up_step"
      end
    end

    test "a step type that does not exist is unknown, and the nearest one is named", ctx do
      add = &%{"op" => "add_step", "group" => "main", "type" => &1, "name" => "Rest"}

      near =
        [add.("delays")]
        |> then(&apply!(ctx, &1))
        |> refusal()
        |> MishkaCmsCore.Localized.unmark()

      assert near =~ "There is no step type delays. Did you mean delay?"

      far =
        [add.("zzz")] |> then(&apply!(ctx, &1)) |> refusal() |> MishkaCmsCore.Localized.unmark()

      assert far =~ "There is no step type zzz."
      refute far =~ "Did you mean"
    end

    test "add_start adds a start with its trigger, set_trigger changes the one it names, remove_start takes it away",
         ctx do
      monday = %{"cron" => "0 9 * * 1"}

      {:ok, _landed} =
        apply!(ctx, [
          %{
            "op" => "add_start",
            "id" => "weekly",
            "name" => "Each Monday",
            "type" => "schedule",
            "settings" => monday
          },
          log("later", "weekly")
        ])

      draft = saved(ctx.workflow).draft

      assert [%{"type" => "manual"}, %{"type" => "schedule", "group" => "weekly"} = weekly] =
               draft["triggers"]

      assert weekly["settings"]["cron"] == "0 9 * * 1"
      assert %{"name" => "Each Monday"} = Enum.find(draft["groups"], &(&1["key"] == "weekly"))

      {:ok, _landed} =
        apply!(ctx, [%{"op" => "set_trigger", "start" => "weekly", "type" => "webhook"}])

      assert ["manual", "webhook"] = Enum.map(saved(ctx.workflow).draft["triggers"], & &1["type"])

      assert refusal(
               apply!(ctx, [%{"op" => "set_trigger", "start" => "gone", "type" => "webhook"}])
             ) =~ "is no start"

      main = Enum.at(draft["triggers"], 0)["group"] || "main"

      assert refusal(apply!(ctx, [%{"op" => "remove_start", "start" => main}])) =~
               "main start stays"

      {:ok, _landed} =
        apply!(ctx, [
          %{"op" => "remove_step", "step" => "later"},
          %{"op" => "remove_start", "start" => "weekly"}
        ])

      draft = saved(ctx.workflow).draft
      assert [%{"type" => "manual"}] = draft["triggers"]
      refute Enum.any?(draft["groups"], &(&1["key"] == "weekly"))
      assert step(ctx.workflow, "wait")
    end

    test "copy_parts copies a step beside it, and a group with what it holds", ctx do
      {:ok, _landed} = apply!(ctx, [%{"op" => "copy_parts", "parts" => ["wait"]}])

      steps = saved(ctx.workflow).draft["steps"]
      assert [%{"group" => "main"}, %{"id" => copy, "group" => "main"}] = steps
      assert step(ctx.workflow, copy)["settings"] == step(ctx.workflow, "wait")["settings"]

      {:ok, _landed} = apply!(ctx, [%{"op" => "copy_parts", "parts" => ["main"]}])
      draft = saved(ctx.workflow).draft
      assert length(draft["groups"]) == 2
      assert length(draft["steps"]) == 4

      assert refusal(apply!(ctx, [%{"op" => "copy_parts", "parts" => ["ghost"]}])) =~
               "There is no step ghost"
    end

    test "move_pipe puts a condition at its place in the order a run tries them", ctx do
      pipe = fn to, value ->
        %{
          "op" => "add_pipe",
          "from" => "main",
          "to" => to,
          "setup" => %{"value" => "input.kind", "is" => "eq", "compared_with" => value}
        }
      end

      {:ok, _landed} =
        apply!(ctx, [
          %{"op" => "add_group", "id" => "one"},
          log("a", "one"),
          %{"op" => "add_group", "id" => "two"},
          log("b", "two"),
          pipe.("one", "first"),
          pipe.("two", "second")
        ])

      {:ok, read} = agent(:read_graph, %{id: ctx.workflow.id}, ctx.admin, ctx.site.id)
      %{id: id} = Enum.find(read.document.edges, &(&1.to == "two"))
      to = fn -> Enum.map(saved(ctx.workflow).draft["pipes"], & &1["to"]) end
      assert to.() == ["one", "two"]

      {:ok, _landed} = apply!(ctx, [%{"op" => "move_pipe", "pipe" => id, "place" => 1}])
      assert to.() == ["two", "one"]

      assert refusal(apply!(ctx, [%{"op" => "move_pipe", "pipe" => id, "place" => 1}])) =~
               "like that already"
    end

    test "a step gets the answer a sandbox run takes, never a run for real, and loses it again",
         ctx do
      answer = &%{"op" => "set_up_step", "step" => "wait", "setup" => %{"sandbox" => &1}}

      {:ok, _landed} =
        apply!(ctx, [answer.(%{"outcome" => "error", "output" => %{"why" => "late"}})])

      assert %{"mode" => "answer", "outcome" => "error", "output" => %{"why" => "late"}} =
               step(ctx.workflow, "wait")["sandbox"]

      for wrong <- [%{"mode" => "run"}, %{"outcome" => "maybe"}, %{"output" => "text"}, "run"],
          do: assert(refusal(apply!(ctx, [answer.(wrong)])) =~ "sandbox takes an outcome")

      {:ok, _landed} = apply!(ctx, [answer.(nil)])
      refute step(ctx.workflow, "wait")["sandbox"]
    end

    test "the time a run may take is lowered, never raised", ctx do
      {:ok, _landed} = apply!(ctx, [%{"op" => "set_run_limit", "seconds" => 600}])
      assert saved(ctx.workflow).max_run_seconds == 600

      assert refusal(apply!(ctx, [%{"op" => "set_run_limit", "seconds" => 900}])) =~
               "max_run_seconds"

      assert saved(ctx.workflow).max_run_seconds == 600
    end

    test "rename gives the workflow a name and a sentence, and keeps the one that is left out",
         ctx do
      rename = &agent(:rename, Map.put(&1, :id, ctx.workflow.id), ctx.admin, ctx.site.id)

      assert {:ok, %{name: "Morning walk"}} = rename.(%{name: "Morning walk"})

      assert {:ok, %{name: "Morning walk", description: "Waits."}} =
               rename.(%{description: "Waits."})

      assert saved(ctx.workflow).name == "Morning walk"
      assert saved(ctx.workflow).draft["meta"]["description"] == "Waits."
      assert refusal(rename.(%{name: "Morning walk"})) =~ "changes nothing"
    end

    test "undo takes the agent's own step back", ctx do
      {:ok, %{change_id: change_id}} =
        apply!(ctx, [%{"op" => "rename_step", "step" => "wait", "name" => "Wait more"}])

      assert step(ctx.workflow, "wait")["name"] == "Wait more"

      assert {:ok, %{undone: ^change_id, saved: true}} =
               agent(:undo, %{id: ctx.workflow.id, change_id: change_id}, ctx.admin, ctx.site.id)

      assert step(ctx.workflow, "wait")["name"] == "Wait"

      assert refusal(agent(:undo, %{id: ctx.workflow.id}, ctx.admin, ctx.site.id)) =~
               "the change_id workflows.apply answered"
    end

    test "check lists what stops a publish", ctx do
      {:ok, _} =
        apply!(ctx, [%{"op" => "add_group", "name" => "Lonely", "id" => "lonely"}])

      assert {:ok, %{problems: [_ | _] = problems}} =
               agent(:read_problems, %{id: ctx.workflow.id}, ctx.admin, ctx.site.id)

      assert Enum.any?(problems, &(&1.container == "lonely"))
    end
  end

  describe "levels, limits and scripts" do
    setup :on!

    test "a group's level is never raised, by workflows.apply or by the builder's own ops", ctx do
      assert refusal(
               apply!(ctx, [
                 %{"op" => "set_up_group", "group" => "main", "setup" => %{"level" => 4}}
               ])
             ) =~ "level"

      {:ok, _lowered} =
        apply!(ctx, [%{"op" => "set_up_group", "group" => "main", "setup" => %{"level" => 1}}])

      raw = %{
        kind: WorkflowKind.key(),
        id: ctx.workflow.id,
        label: "Raw",
        ops: [%{"kind" => "set_data", "id" => "main", "path" => ["level"], "value" => 2}]
      }

      assert {:error, error} =
               AgentKindDocument
               |> Ash.ActionInput.for_action(:apply_ops, raw,
                 actor: ctx.admin,
                 tenant: ctx.site.id,
                 context: @agent
               )
               |> Ash.run_action()

      assert Exception.message(error) =~ "does not raise the level"
    end

    test "a group's budget is lowered, never raised or cleared", ctx do
      budget = &apply!(ctx, [%{"op" => "set_up_group", "group" => "main", "setup" => &1}])

      {:ok, _set} = budget.(%{"budget" => 2})
      {:ok, _lowered} = budget.(%{"budget" => 0.5})
      assert refusal(budget.(%{"budget" => 1})) =~ "does not raise or clear the budget"
      assert refusal(budget.(%{"budget" => nil})) =~ "does not raise or clear the budget"
    end

    test "a whole draft that raises a limit is refused; one that lowers it is kept", ctx do
      stamp = saved(ctx.workflow).draft_revision
      raised = put_in(@draft, ["limits"], %{"max_steps" => 5000})

      assert refusal(
               agent(
                 :draft,
                 %{id: ctx.workflow.id, draft: raised, stamp: stamp},
                 ctx.admin,
                 ctx.site.id
               )
             ) =~
               "max_steps"

      lowered = put_in(@draft, ["limits"], %{"max_steps" => 10})

      assert {:ok, %{saved: true}} =
               agent(
                 :draft,
                 %{id: ctx.workflow.id, draft: lowered, stamp: stamp},
                 ctx.admin,
                 ctx.site.id
               )
    end

    test "a script needs the script permission, and its limits are a person's", ctx do
      editor =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      [
        project_id: ctx.project.id,
        user_id: editor.id,
        role: :editor,
        actor: ctx.admin,
        tenant: ctx.site.id
      ]
      |> Generator.project_member()
      |> Generator.generate()

      script = %{
        "op" => "add_step",
        "type" => "script.lua",
        "group" => "main",
        "id" => "calc",
        "settings" => %{"code" => "return 1"}
      }

      assert {:error, error} =
               agent(
                 :apply,
                 %{id: ctx.workflow.id, label: "Script", ops: [script]},
                 editor,
                 ctx.site.id
               )

      assert Exception.message(error) =~ "admin:dashboard:automation:script"

      over = put_in(script, ["settings", "time_limit_ms"], 99_999)
      assert refusal(apply!(ctx, [over])) =~ "ops.0.time_limit_ms"

      assert {:ok, %{saved: true}} = apply!(ctx, [script])
      assert step(ctx.workflow, "calc")["settings"]["code"] == "return 1"
    end
  end

  describe "a whole draft" do
    setup :on!

    test "a stale stamp is refused and the open builder keeps its work", ctx do
      {:ok, %{saved: true}} =
        apply!(ctx, [%{"op" => "rename_step", "step" => "wait", "name" => "Kept"}])

      stale = saved(ctx.workflow).draft_revision - 1
      other = put_in(@draft, ["steps", Access.at(0), "name"], "Over it")

      assert refusal(
               agent(
                 :draft,
                 %{id: ctx.workflow.id, draft: other, stamp: stale},
                 ctx.admin,
                 ctx.site.id
               )
             ) =~
               "is stale"

      assert step(ctx.workflow, "wait")["name"] == "Kept"
    end

    test "one with the settings it read before a person changed them leaves the new ones, and says so",
         ctx do
      stamp = saved(ctx.workflow).draft_revision
      Ash.Seed.update!(ctx.workflow, %{run_mode: :memory, max_run_seconds: 900})

      older =
        @draft
        |> put_in(["steps", Access.at(0), "name"], "Agent's")
        |> put_in(["limits"], %{"run_mode" => "durable", "max_run_seconds" => 600})

      {:ok, %{saved: true, left_out: left_out}} =
        agent(
          :draft,
          %{id: ctx.workflow.id, draft: older, stamp: stamp},
          ctx.admin,
          ctx.site.id
        )

      assert %{run_mode: :memory, max_run_seconds: 900} = saved(ctx.workflow)
      assert step(ctx.workflow, "wait")["name"] == "Agent's"
      assert Enum.map(left_out, &(&1 =~ "limits.")) == [true, true]
    end
  end

  describe "sites" do
    setup :on!

    test "another site's admin reaches nothing; a master reaches it on its site", ctx do
      other = create_site!()

      stranger =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      assert {:error, _refused} = agent(:read_graph, %{id: ctx.workflow.id}, stranger, other.id)

      assert {:error, _refused} =
               agent(:read_graph, %{id: ctx.workflow.id}, stranger, ctx.site.id)

      master = create_user_with_permissions!(["*"], [])
      acting = MishkaCmsCore.Accounts.AdminSite.acting(master, ctx.site.id)

      assert {:ok, %{document: _doc}} =
               agent(:read_graph, %{id: ctx.workflow.id}, acting, ctx.site.id)
    end
  end
end
