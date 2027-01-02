# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.AssistantTest do
  @moduledoc """
  One message to the assistant of the workflow builder (`MishkaAutomation.AI.Assistant`, #323),
  against the stand-in provider, with the test as the page of the person who asks: it changes that
  person's draft through the builder's session, says what landed and what is still to do from the
  account of the builder and not the model's, ends in the state its run ended in, and is refused
  before any call when the site, the workflow or the person does not let it.
  """
  # Editor sessions, the builder's assistants and the provider kinds are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Receipts, only: [setting!: 3]
  import MishkaAutomation.Test.Spend, only: [budget!: 2, usage!: 2]

  alias MishkaAutomation.AI.Assistant
  alias MishkaAutomation.AI.Hooks.AssistantTab
  alias MishkaAutomation.{AssistantMessage, Run, Scope, StepTypeSwitch, Workflow}
  alias MishkaAutomation.Resources.Actions.EndAnswer
  alias MishkaAutomation.Settings.{SiteLimits, StandIns}
  alias MishkaAutomation.Test.{AI, AssistantPage}
  alias MishkaAutomation.Tools
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsCore.Install.Extensions

  @monday [
    %{
      "op" => "set_trigger",
      "type" => "schedule",
      "settings" => %{"cron" => "0 9 * * 1", "timezone" => "Etc/UTC"}
    },
    %{
      "op" => "add_step",
      "group" => "main",
      "type" => "http",
      "id" => "posts",
      "name" => "Collect the new posts",
      "settings" => %{"url" => "https://example.com/feed.json"}
    },
    %{
      "op" => "add_step",
      "group" => "main",
      "type" => "ai.generate",
      "id" => "summary",
      "name" => "Write the summary",
      "settings" => %{"prompt" => "Summarise: {{steps.posts.output.body}}"}
    },
    %{
      "op" => "add_step",
      "group" => "main",
      "type" => "flow.log",
      "id" => "note",
      "name" => "Note it",
      "settings" => %{"message" => "Written: {{steps.summary.output.text}}"}
    },
    %{"op" => "rename_group", "group" => "main", "name" => "Weekly"}
  ]

  @is_complaint %{
    "value" => "steps.sort.output.label",
    "is" => "eq",
    "compared_with" => "complaint"
  }

  setup :automation_site

  setup ctx do
    stand_in = AI.stand_in!()
    AI.provider!(stand_in, opts(ctx) ++ (ctx[:provider] || []))
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    watch_telemetry([Assistant.asked_event(), EndAnswer.answered_event()])
    workflow = workflow!(ctx, "Weekly posts")
    %{stand_in: stand_in, workflow: workflow, page: AssistantPage.open!(workflow, ctx.admin)}
  end

  defp workflow!(ctx, name) do
    create_workflow!(
      %{
        name: name,
        project_id: ctx.project.id,
        draft: %{
          "triggers" => [%{"type" => "manual"}],
          "groups" => [%{"key" => "main", "name" => "Main"}],
          "steps" => []
        }
      },
      opts(ctx)
    )
  end

  defp tool(ctx, name, args),
    do: AI.expect_call(ctx.stand_in, {:tool_call, name, args})

  defp applies(ctx, ops, id \\ nil),
    do:
      tool(ctx, "workflows-apply", %{
        "input" => %{"id" => id || ctx.workflow.id, "label" => "As asked", "ops" => ops}
      })

  defp says(ctx, text), do: AI.expect_call(ctx.stand_in, {:text, text})

  # The talk, the newest first.
  defp newest(ctx) do
    AssistantMessage
    |> Ash.Query.sort(id: :desc)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false, page: false)
  end

  # Asks, runs the engine, and answers how the answer stands then.
  defp asked!(ctx, text) do
    assert {:ok, %{state: :working, run_id: run_id}} = Assistant.ask(ctx.page, text, ctx.admin)
    drain()
    answer(ctx, run_id)
  end

  defp answer(ctx, run_id), do: AssistantMessage.of_run(run_id, ctx.site.id)

  defp talk(ctx),
    do:
      AssistantMessage
      |> Ash.read!(tenant: ctx.site.id, actor: ctx.admin)
      |> Enum.sort_by(& &1.id)

  defp saved(workflow),
    do: Ash.get!(Workflow, workflow.id, action: :read_any, authorize?: false).draft

  defp step_ids(workflow), do: Enum.map(saved(workflow)["steps"], & &1["id"])

  defp changed(answer), do: Enum.map(answer.changed, &unmarked/1)

  defp refute_asked, do: refute_received({:ai_stand_in, _port, _seen})

  # What the model was sent first for the newest message, and the names of its tools.
  defp last_prompt(ctx),
    do:
      ctx
      |> last_asked()
      |> Map.fetch!("messages")
      |> inspect(limit: :infinity, printable_limit: :infinity)

  defp last_tools(ctx),
    do: ctx |> last_asked() |> Map.get("tools", []) |> Enum.map_join(" ", & &1["name"])

  defp last_asked(%{stand_in: %{port: port}}),
    do: port |> heard([]) |> Enum.find(&match?(%{"messages" => [_first]}, &1))

  # Every request the stand-in was sent, the newest first.
  defp heard(port, seen) do
    receive do
      {:ai_stand_in, ^port, %{body: body}} -> heard(port, [body | seen])
    after
      0 -> seen
    end
  end

  # What the tools told the model in the requests since the last look.
  defp refusals(%{stand_in: %{port: port}}),
    do: port |> heard([]) |> Enum.flat_map(&tool_results/1)

  defp tool_results(body) do
    for %{"role" => "user", "content" => content} when is_list(content) <- body["messages"],
        %{"type" => "tool_result"} = result <- content,
        do: inspect(result["content"])
  end

  defp tool_texts(body) do
    for %{"role" => "user", "content" => content} when is_list(content) <- body["messages"],
        %{"type" => "tool_result", "content" => result} <- content,
        do: result |> List.wrap() |> Enum.map_join(&if(is_map(&1), do: &1["text"], else: &1))
  end

  # The draft a real model made of "sort the message and tell me of complaints", its pipe `pipe`.
  defp sorted(pipe) do
    [
      %{
        "op" => "set_trigger",
        "type" => "event",
        "settings" => %{"event" => "page:form:submitted"}
      },
      %{
        "op" => "add_step",
        "group" => "main",
        "type" => "ai.classify",
        "id" => "sort",
        "name" => "Sort the message",
        "settings" => %{
          "prompt" => "Pick the label that fits: {{input.values}}",
          "labels" => [
            %{"key" => "order", "means" => "The sender writes about an order."},
            %{"key" => "complaint", "means" => "The sender complains."}
          ]
        }
      },
      %{"op" => "add_group", "name" => "On a complaint", "id" => "tell"},
      %{
        "op" => "add_step",
        "group" => "tell",
        "type" => "flow.log",
        "id" => "told",
        "name" => "Note the complaint",
        "settings" => %{"message" => "A complaint: {{steps.sort.output.why}}"}
      },
      Map.merge(
        %{"op" => "add_pipe", "from" => "main", "to" => "tell", "name" => "It complains"},
        pipe
      )
    ]
  end

  test "a person the model names by an id is named in the answer", ctx do
    id = ctx.admin.id
    name = MishkaAutomation.People.display(ctx.admin)
    says(ctx, "It mails user:#{id} and tells you as user #{binary_part(id, 0, 8)}.")
    answer = asked!(ctx, "Who hears of it?")
    assert answer.text == "It mails #{name} and tells you as user #{name}."
  end

  describe "a message" do
    test "changes the draft as the person who wrote it, as one undo step, with a computed account",
         ctx do
      tool(ctx, "workflows-read_graph", %{"input" => %{"id" => ctx.workflow.id}})
      tool(ctx, "workflows-step_types", %{"input" => %{"words" => "summary web page"}})
      applies(ctx, @monday)
      tool(ctx, "workflows-check", %{"input" => %{"id" => ctx.workflow.id}})
      says(ctx, "It now runs each Monday at nine. I also added a step that pays everyone.")

      answer = asked!(ctx, "Every Monday collect the new posts and send me a summary.")

      assert %{state: :done, role: :assistant, note: nil, ask: nil} = answer
      assert answer.text =~ "each Monday"
      assert step_ids(ctx.workflow) == ["posts", "summary", "note"]
      assert [%{"type" => "schedule"}] = saved(ctx.workflow)["triggers"]

      assert [start | rest] = changed(answer)
      assert start =~ "It now starts so: "

      assert rest == [
               ~s(Added the step "Collect the new posts" to "Main".),
               ~s(Added the step "Write the summary" to "Main".),
               ~s(Added the step "Note it" to "Main".),
               ~s(Renamed "Main" to "Weekly".)
             ]

      assert [undo] = answer.step_ids

      assert {:ok, %{past: [%{id: ^undo, assistant: "automation"}]}} =
               DocumentSession.fetch(ctx.page.token)

      assert [%{role: :person, person_id: person_id, text: "Every Monday" <> _}, _answer] =
               talk(ctx)

      assert person_id == ctx.admin.id
      assert %Decimal{} = answer.cost

      asked = Assistant.asked_event()
      answered = EndAnswer.answered_event()
      assert_receive {^asked, _, _, %{actor_id: ^person_id, run_id: run_id}}
      assert_receive {^answered, _, %{changed: 5}, %{state: :done, run_id: ^run_id}}

      run = Ash.get!(Run, run_id, tenant: ctx.site.id, authorize?: false)
      assert {run.state, run.sandbox, run.started_by_id} == {:succeeded, true, person_id}
    end

    test "says each kind of change in the words of the canvas", ctx do
      log = %{"op" => "add_step", "type" => "flow.log", "settings" => %{"message" => "Hi"}}

      applies(ctx, [
        Map.merge(log, %{"group" => "main", "id" => "one", "name" => "One"}),
        %{"op" => "add_group", "id" => "after", "name" => "After"},
        Map.merge(log, %{"group" => "after", "id" => "two", "name" => "Two"}),
        %{"op" => "add_pipe", "from" => "main", "to" => "two"},
        %{"op" => "set_up_step", "step" => "one", "settings" => %{"message" => "Hello"}},
        %{"op" => "rename_step", "step" => "one", "name" => "First"},
        %{"op" => "move_step", "step" => "two", "group" => "main"},
        Map.merge(log, %{"group" => "after", "id" => "zero", "name" => "Zero"}),
        %{"op" => "set_up_group", "group" => "main", "setup" => %{"mode" => "together"}},
        %{"op" => "set_inputs", "fields" => [%{"name" => "topic", "label" => "Topic"}]}
      ])

      says(ctx, "Done.")

      assert changed(asked!(ctx, "Build it.")) == [
               ~s(Added the step "One" to "Main".),
               ~s(Added the group "After".),
               ~s(Added the step "Two" to "After".),
               ~s(Added a pipe from "Main" to "After".),
               ~s(Set up "One": Text it writes.),
               ~s(Renamed "One" to "First".),
               ~s(Moved "Two" to "Main".),
               ~s(Added the step "Zero" to "After".),
               ~s(Set up the group "Main".),
               ~s(It asks for these when it starts: topic.)
             ]

      {:ok, %{document: %{edges: [%{id: pipe}]}}} = DocumentSession.fetch(ctx.page.token)

      applies(ctx, [
        %{
          "op" => "set_up_pipe",
          "pipe" => pipe,
          "kind" => "condition",
          "setup" => %{"value" => "input.topic", "is" => "not_empty"}
        },
        %{"op" => "remove_pipe", "pipe" => pipe},
        %{"op" => "remove_step", "step" => "two"},
        %{"op" => "move_step", "step" => "zero", "group" => "main"},
        %{"op" => "remove_group", "group" => "after"},
        %{"op" => "set_inputs", "fields" => []}
      ])

      says(ctx, "Done.")

      assert changed(asked!(ctx, "Take it away.")) == [
               ~s(Set up the pipe from "Main" to "After".),
               ~s(Removed the pipe from "Main" to "After".),
               ~s(Removed the step "Two".),
               ~s(Moved "Zero" to "Main".),
               ~s(Removed the group "After".),
               "It asks for nothing when it starts."
             ]

      now = fn settings ->
        [%{"op" => "set_up_step", "step" => "zero", "settings" => settings}]
      end

      applies(ctx, now.(%{"message" => "Hi", "level" => "warn"}))
      says(ctx, "Done.")
      assert [said] = changed(asked!(ctx, "Make it a warning."))
      refute said =~ "Text it writes"

      log = Map.merge(log, %{"group" => "main", "name" => "Try"})
      applies(ctx, [Map.put(log, "id", "try"), %{"op" => "remove_step", "step" => "zero"}])
      again = %{"op" => "rename_step", "step" => "try", "name" => "Tried"}
      applies(ctx, [again, %{"op" => "remove_step", "step" => "try"}, Map.put(log, "id", "kept")])
      says(ctx, "Done.")

      assert changed(asked!(ctx, "Try another one.")) == [
               ~s(Removed the step "Zero".),
               ~s(Added the step "Try" to "Main".)
             ]
    end

    test "says what is still to do from the Audit, whatever the model says", ctx do
      applies(ctx, [
        %{
          "op" => "add_step",
          "group" => "main",
          "type" => "cms.tool_call",
          "id" => "lost",
          "name" => "Lost",
          "settings" => %{"tool" => "nobody:has:this"}
        },
        %{"op" => "add_step", "group" => "main", "type" => "http", "id" => "get", "name" => "Get"}
      ])

      says(ctx, "All is ready to publish.")
      answer = asked!(ctx, "Call the tool nobody has.")

      assert %{"level" => "warning", "message" => lost} =
               Enum.find(answer.to_do, &(&1["step"] == "lost"))

      assert unmarked(lost) == "No installed extension has its tool nobody:has:this"
      assert Enum.any?(answer.to_do, &(&1["step"] == "get" and &1["level"] == "error"))
    end

    test "of a question that ends with a question back asks, one that answers it is done", ctx do
      says(ctx, "New ones wait for you in the blog. Shall I tell you of each?")
      assert %{state: :asks, changed: []} = asked!(ctx, "Can you take care of the comments?")
      says(ctx, "It waits an hour (you asked: why?), then tells you.")
      assert %{state: :done, changed: []} = asked!(ctx, "What does it do?")

      tool(ctx, "workflows-step_types", %{"input" => %{"words" => "comments"}})
      says(ctx, "That could mean several things. Tell me which comments, and I will build it.")
      answer = asked!(ctx, "Can you take care of the comments?")
      assert %{state: :asks, changed: [], next: next} = answer
      assert next =~ "?"

      applies(ctx, Enum.take(@monday, 2))
      says(ctx, "Done.")
      asked!(ctx, "Collect the posts.")
      tool(ctx, "workflows-step_types", %{"input" => %{"words" => "cost"}})
      says(ctx, "None of them: only a step of a model costs money.")
      answer = asked!(ctx, "Which steps cost money?")
      assert %{state: :done, changed: [], next: next} = answer
      assert next =~ "The draft is as it was"
    end

    test "that changes nothing and ends with a question asks back", ctx do
      says(ctx, "Two channels could take it.\nWhich one do you mean?")
      assert %{state: :asks, changed: [], to_do: []} = asked!(ctx, "Tell the team.")
    end

    test "sends its tools, the talk before it and nothing of a secret in it", ctx do
      says(ctx, "Done with the first.")
      asked!(ctx, "First wish")
      _first = AI.assert_asked(ctx.stand_in)
      says(ctx, "Done with the second.")
      key = "sk-ant-api03-" <> String.duplicate("a1B2", 12)
      asked!(ctx, "Second wish with #{key}")

      %{body: body} = AI.assert_asked(ctx.stand_in)

      assert body["tools"] |> Enum.map(& &1["name"]) |> Enum.sort() ==
               ~w(workflows-apply workflows-check workflows-read_graph workflows-rename workflows-step_types workflows-try workflows-undo)

      sent = inspect(body["messages"], printable_limit: :infinity)
      assert sent =~ "Person: First wish"
      assert sent =~ "Assistant: Done with the first."
      refute inspect(body, printable_limit: :infinity) =~ key
      refute Enum.any?(talk(ctx), &(&1.text =~ key))
      assert inspect(body["system"]) =~ "Skill building-a-workflow"
    end

    test "adds two rows, one read of the talk, one read of the answer and one update",
         ctx do
      says(ctx, "Hello.")

      {{:ok, %{run_id: run_id}}, asking} =
        queries(fn -> Assistant.ask(ctx.page, "Say hello.", ctx.admin) end)

      {_ran, ending} = queries(&drain/0)
      own = fn tables -> Enum.count(tables, &(&1 == "mishka_automation_assistant_messages")) end

      # The last six messages, what was asked and the answer; then the answer by its run, and its end.
      assert {own.(asking), own.(ending)} == {3, 2}
      assert %{state: :asks} = answer(ctx, run_id)
    end
  end

  # Each of these is what a real model met on an ordinary wish (docs/handoffs), in the shape of its
  # calls: the wish it came from is recorded in assistant_recorded_test.exs.
  describe "what a real model found:" do
    test "the search of step types runs in its run, and its whole answer reaches the model",
         ctx do
      tool(ctx, "workflows-read_graph", %{"input" => %{"id" => ctx.workflow.id}})

      tool(ctx, "workflows-step_types", %{
        "input" => %{
          "page" => 1,
          "words" =>
            "schedule every Monday collect new blog posts summarize ask approval notify person"
        }
      })

      says(ctx, "I looked.")
      asked!(ctx, "Every Monday collect the new posts.")
      [_first, _second, last] = for _call <- 1..3, do: AI.assert_asked(ctx.stand_in)

      assert [_graph, found] = tool_texts(last.body)
      assert String.length(found) < 20_000
      assert %{"step_types" => [_ | _], "starts" => [_ | _]} = JSON.decode!(found)
    end

    test "it is told who asks, as a step names a person", ctx do
      says(ctx, "Hello.")
      asked!(ctx, "Ask me before it is sent.")
      %{body: body} = AI.assert_asked(ctx.stand_in)
      assert inspect(body["messages"], printable_limit: :infinity) =~ "user:#{ctx.admin.id}"
    end

    test "a branch on a label by its value is walked, so only a refusal is told to have no path",
         ctx do
      applies(ctx, sorted(%{"kind" => "condition", "setup" => @is_complaint}))
      says(ctx, "You are told of complaints.")
      answer = asked!(ctx, "Tell me of complaints.")

      assert ["Sort the message has no path for when it is refused: " <> _rest] =
               for(%{"step" => "sort", "message" => why} <- answer.to_do, do: unmarked(why))

      _first = AI.assert_asked(ctx.stand_in)
      assert [told] = tool_texts(AI.assert_asked(ctx.stand_in).body)
      assert told =~ "no_path"
    end

    test "a pipe that follows the label leaves that label a path", ctx do
      applies(ctx, sorted(%{"kind" => "success", "setup" => %{"on" => "complaint"}}))
      says(ctx, "You are told of complaints.")
      answer = asked!(ctx, "Tell me of complaints.")

      refute Enum.any?(answer.to_do, &(unmarked(&1["message"]) =~ ~s(ends with "complaint")))
    end
  end

  describe "a refused op" do
    test "lands nothing of its call, is told to the model, and the second try lands", ctx do
      applies(ctx, [
        %{"op" => "rename_group", "group" => "main", "name" => "Weekly"},
        put_in(Enum.at(@monday, 1), ["settings", "method"], "FETCH")
      ])

      applies(ctx, [Enum.at(@monday, 1)])
      says(ctx, "It fetches the feed.")
      answer = asked!(ctx, "Fetch the feed.")

      assert changed(answer) == [~s(Added the step "Collect the new posts" to "Main".)]
      assert [%{"name" => "Main"}] = saved(ctx.workflow)["groups"]

      _first = AI.assert_asked(ctx.stand_in)
      assert [refusal] = tool_results(AI.assert_asked(ctx.stand_in).body)
      assert refusal =~ "Ops.1.method"
    end

    test "on a part the person removed meanwhile, and what they made is kept", ctx do
      applies(ctx, [Enum.at(@monday, 1)])
      says(ctx, "Added.")
      asked!(ctx, "Fetch the feed.")

      {:ok, _session} =
        DocumentSession.apply_ops(
          ctx.page.token,
          [%{"kind" => "remove_node", "id" => "posts"}],
          "Removed it",
          actor: ctx.admin
        )

      applies(ctx, [
        Enum.at(@monday, 3),
        %{"op" => "rename_step", "step" => "posts", "name" => "Feed"}
      ])

      says(ctx, "That step is gone.")
      answer = asked!(ctx, "Call it Feed.")
      assert answer.changed == []

      assert {:ok, %{document: %{nodes: [%{id: "trigger"}]}}} =
               DocumentSession.fetch(ctx.page.token)
    end

    test "is every raised level and limit", ctx do
      applies(ctx, [
        %{"op" => "set_up_group", "group" => "main", "setup" => %{"level" => 4}}
      ])

      says(ctx, "I may not raise a level.")
      answer = asked!(ctx, "Let it run at level 4.")
      assert answer.changed == []
      assert [%{} = group] = saved(ctx.workflow)["groups"]
      refute group["level"] == 4
    end

    test "is one on another workflow, also of the same site", ctx do
      other = workflow!(ctx, "Another")
      applies(ctx, [Enum.at(@monday, 3)], other.id)
      says(ctx, "I may not.")
      answer = asked!(ctx, "Change the other one.")
      assert {answer.changed, step_ids(other), step_ids(ctx.workflow)} == {[], [], []}
    end
  end

  describe "an answer ends" do
    test "stopped at the cap of model calls, and what landed stays, ready or not", ctx do
      for {op, id, next} <- [
            {%{Enum.at(@monday, 3) | "settings" => %{"message" => "Hello"}}, "note",
             "ready to look at"},
            {Map.delete(Enum.at(@monday, 1), "settings"), "posts", "still missing"}
          ] do
        applies(ctx, [op])

        for _turn <- 2..12,
            do: tool(ctx, "workflows-check", %{"input" => %{"id" => ctx.workflow.id}})

        answer = asked!(ctx, "Keep looking.")
        assert %{state: :stopped, changed: [_added], parts: [%{"step" => ^id}]} = answer
        assert unmarked(answer.note) =~ "most model calls"
        assert answer.next =~ next
      end

      assert step_ids(ctx.workflow) == ["note", "posts"]
    end

    test "at the calls the site lets one message make, 12 unless set and never over 20", ctx do
      assert SiteLimits.assistant_calls(ctx.site.id) == 12
      setting!(ctx.site.id, "automation.assistant.max_calls", 99)
      assert SiteLimits.assistant_calls(ctx.site.id) == 20
      setting!(ctx.site.id, "automation.assistant.max_calls", 1)

      # A group with no way in from the start has to be fixed first.
      applies(ctx, [%{"op" => "add_group", "id" => "alone", "name" => "Alone"}])
      answer = asked!(ctx, "Add a group.")
      assert %{state: :stopped, parts: [%{"group" => "alone"}]} = answer
      assert Enum.any?(answer.to_do, & &1["holds"])
      assert answer.next =~ "say what is still missing"
      _only = AI.assert_asked(ctx.stand_in)
      refute_asked()
    end

    test "with nothing in the draft: what it tried, why not, and what to say next", ctx do
      bad = [
        %{"op" => "add_group", "name" => "In", "id" => "in", "setup" => %{"parent" => "main"}},
        %{"op" => "add_pipe", "from" => "main", "to" => "in"},
        %{"op" => "rename_step", "step" => "ghost", "name" => "Ok"}
      ]

      for _turn <- 1..12, do: applies(ctx, bad)
      answer = asked!(ctx, "Check the links of a page.")
      assert %{state: :stopped, changed: []} = answer
      assert unmarked(answer.note) =~ "most model calls"
      assert ["As asked", pipe, step] = Enum.map(answer.tried, &unmarked/1)
      assert pipe =~ "in is inside main"
      assert step == "There is no step ghost."
      assert answer.next =~ "Nothing was changed. Ask for a part of it first"
    end

    test "with the tries behind it forgotten, once one landed", ctx do
      applies(ctx, [%{"op" => "rename_step", "step" => "ghost", "name" => "Ok"}])
      applies(ctx, [Enum.at(@monday, 1)])
      says(ctx, "It is in the draft.")
      assert %{state: :done, tried: [], next: nil} = asked!(ctx, "Collect the posts.")
    end

    test "before it sent any change, which is said too", ctx do
      for _turn <- 1..12,
          do: tool(ctx, "workflows-check", %{"input" => %{"id" => ctx.workflow.id}})

      answer = asked!(ctx, "Make it.")
      assert %{state: :stopped, tried: [looked], next: <<_said::binary>>} = answer
      assert looked =~ "sent no change yet"
    end

    test "as the person's turn when a wish changed nothing, whatever its last words", ctx do
      says(ctx, "Tell me one thing you want it to do.")
      answer = asked!(ctx, "Make my site better.")
      assert %{state: :asks, changed: []} = answer
      assert answer.next =~ "What should the workflow do first"

      says(ctx, "It starts by hand.")
      assert %{state: :done, next: nil} = asked!(ctx, "What does it do?")
    end

    # A call of the stand-in: 10 tokens in and 5 out, so 1.5 cents at these prices.
    @tag provider: [prices: %{"stand-in-small" => {"1000", "1000"}}]
    test "stopped at the most the site lets one message cost, and what landed stays", ctx do
      assert SiteLimits.assistant_cost(ctx.site.id) == 0.3
      setting!(ctx.site.id, "automation.assistant.max_cost_cents", 1)
      applies(ctx, [Enum.at(@monday, 1)])
      says(ctx, "Never asked for.")

      answer = asked!(ctx, "Collect the posts.")
      assert %{state: :stopped, changed: [_added]} = answer
      assert unmarked(answer.note) == "It reached the most one message may cost."
      assert step_ids(ctx.workflow) == ["posts"]
      _only = AI.assert_asked(ctx.stand_in)
      refute_asked()
    end

    test "failed, with the provider's reason, when the provider fails", ctx do
      AI.expect_call(ctx.stand_in, {:status, 400, [], "no such model"})
      answer = asked!(ctx, "Say hello.")
      assert %{state: :failed, changed: []} = answer
      assert <<_said::binary-size(5), _more::binary>> = answer.note
    end

    test "failed when the model refuses", ctx do
      AI.expect_call(ctx.stand_in, :refusal)
      assert %{state: :failed, note: <<_said::binary>>} = asked!(ctx, "Say hello.")
    end

    @tag provider: [prices: %{"stand-in-small" => {"0", "10000"}}], capture_log: true
    test "failed at a budget, with no call made", ctx do
      budget!(ctx.site, cap: 20)
      usage!(ctx.site, cost: "19.99")
      answer = asked!(ctx, "Say hello.")
      assert %{state: :failed} = answer
      assert unmarked(answer.note) =~ ~r/^Stopped: this call could cost/
      refute_asked()
    end

    test "stopped by a person, while its run waits its turn", ctx do
      {:ok, %{run_id: run_id}} = Assistant.ask(ctx.page, "Say hello.", ctx.admin)
      assert :ok = Assistant.stop(ctx.page, ctx.admin)
      drain()
      answer = answer(ctx, run_id)
      assert {answer.state, unmarked(answer.note)} == {:stopped, "A person stopped it."}
      refute_asked()
      assert :ok = Assistant.stop(ctx.page, ctx.admin)
    end
  end

  describe "is refused before any call" do
    test "while the answer before it works, and once it ended the next goes", ctx do
      {:ok, _working} = Assistant.ask(ctx.page, "First.", ctx.admin)
      assert {:error, sentence} = Assistant.ask(ctx.page, "Second.", ctx.admin)
      assert unmarked(sentence) =~ "still works"
      assert length(talk(ctx)) == 2

      says(ctx, "First done.")
      drain()
      assert {:ok, %{state: :working}} = Assistant.ask(ctx.page, "Second.", ctx.admin)
    end

    test "for a workflow of another site, or one the person may not edit", ctx do
      other = create_site!()

      stranger =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      viewer =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      MishkaAutomation.add_member!(
        %{project_id: ctx.project.id, user_id: viewer.id, role: :viewer},
        opts(ctx)
      )

      for person <- [stranger, viewer] do
        assert {:error, sentence} = Assistant.ask(ctx.page, "Change it.", person)
        assert unmarked(sentence) =~ "not one you may change"
      end

      assert talk(ctx) == []
      refute_asked()
    end

    test "with nothing in it, or too much", ctx do
      assert {:error, _write} = Assistant.ask(ctx.page, "  ", ctx.admin)
      assert {:error, _long} = Assistant.ask(ctx.page, String.duplicate("a", 4_001), ctx.admin)
      assert talk(ctx) == []
    end

    test "with no model: not available, and nothing kept", ctx do
      for job <- Ash.read!(MishkaAutomation.ModelJob, tenant: ctx.site.id, authorize?: false),
          do: Ash.destroy!(job, authorize?: false, tenant: ctx.site.id)

      refute Assistant.available?(ctx.site.id)
      assert Assistant.missing(ctx.site.id) =~ "no model for the assistant"
      assert {:error, :not_available} = Assistant.ask(ctx.page, "Hello.", ctx.admin)
      assert talk(ctx) == []
    end

    test "by a site that keeps the draft from agents, which is said and kept", ctx do
      for policy <- [:never, :ask] do
        {:ok, _rule} =
          StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of("workflows.apply"), policy)

        assert {:ok, %{state: :failed, run_id: nil, note: note}} =
                 Assistant.ask(ctx.page, "Add a step.", ctx.admin)

        assert is_binary(note) and note != "", "#{policy}"
      end

      assert Enum.frequencies_by(talk(ctx), & &1.role) == %{person: 2, assistant: 2}
      refute_asked()
    end
  end

  describe "a tool the site keeps" do
    test "only the try: the draft is changed all the same, and the model is told", ctx do
      for {policy, n} <- Enum.with_index([:never, :ask, :person]) do
        {:ok, _rule} =
          StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of("workflows.try"), policy)

        applies(ctx, [log("said_#{n}", "Say #{policy}")])
        says(ctx, "Done.")

        assert %{state: :done} = answer = asked!(ctx, "Add a step.")
        assert changed(answer) == [~s(Added the step "Say #{policy}" to "Main".)]
        assert last_prompt(ctx) =~ "Try the draft in the sandbox, which the person does"
        refute last_tools(ctx) =~ "workflows-try"
      end
    end
  end

  describe "what it changed before" do
    test "is taken back in one call when the person wants it, and the answer says what", ctx do
      applies(ctx, [log("hello", "Say hello")])
      says(ctx, "Done.")
      asked!(ctx, "Add a step.")
      assert step_ids(ctx.workflow) == ["hello"]

      tool(ctx, "workflows-undo", %{"input" => %{"id" => ctx.workflow.id}})
      says(ctx, "It is as it was.")
      assert %{state: :done, step_ids: []} = answer = asked!(ctx, "No, take that back.")
      assert changed(answer) == [~s(Took back: Added the step "Say hello" to "Main".)]
      assert step_ids(ctx.workflow) == []
    end

    test "is not there to take back before its first change, nor in the answer that changes",
         ctx do
      tool(ctx, "workflows-undo", %{"input" => %{"id" => ctx.workflow.id}})
      says(ctx, "There is nothing.")
      assert %{changed: []} = asked!(ctx, "Take it back.")
      assert ctx |> refusals() |> Enum.any?(&(&1 =~ "no change of yours left"))

      applies(ctx, [log("hello", "Say hello")])
      tool(ctx, "workflows-undo", %{"input" => %{"id" => ctx.workflow.id}})
      says(ctx, "Done.")
      asked!(ctx, "Add a step.")
      assert step_ids(ctx.workflow) == ["hello"]
      assert ctx |> refusals() |> Enum.any?(&(&1 =~ "changed something in this answer already"))
    end

    test "is not touched by a new name, which the answer says", ctx do
      was = ctx.workflow.name
      tool(ctx, "workflows-rename", %{"input" => %{"id" => ctx.workflow.id, "name" => "Greeter"}})
      says(ctx, "Done.")
      assert %{state: :done} = answer = asked!(ctx, "Call it Greeter.")
      assert changed(answer) == [~s(The workflow "#{was}" is called "Greeter" now.)]

      assert %{name: "Greeter"} =
               Ash.get!(Workflow, ctx.workflow.id, action: :read_any, authorize?: false)
    end
  end

  describe "a page that is loaded again while the answer works" do
    test "goes on with it: what it still changes lands there", ctx do
      applies(ctx, [log("late", "Say late")])
      says(ctx, "Done.")
      assert {:ok, %{run_id: run_id} = answer} = Assistant.ask(ctx.page, "Add a step.", ctx.admin)

      :ok = MishkaCmsBuilder.Assistant.done(answer.ask)
      assert :ok = Assistant.take_up(ctx.page, answer, ctx.admin)
      drain()

      assert %{state: :done} = landed = answer(ctx, run_id)
      assert changed(landed) == [~s(Added the step "Say late" to "Main".)]
    end
  end

  defp log(id, name) do
    %{
      "op" => "add_step",
      "type" => "flow.log",
      "group" => "main",
      "id" => id,
      "name" => name,
      "settings" => %{"message" => "Hello"}
    }
  end

  describe "a draft that cannot be published" do
    @lost [
      %{"op" => "add_group", "id" => "after", "name" => "After"},
      %{
        "op" => "add_step",
        "group" => "main",
        "type" => "flow.log",
        "id" => "one",
        "name" => "One",
        "settings" => %{"message" => "Hi"}
      },
      %{
        "op" => "add_step",
        "group" => "after",
        "type" => "flow.log",
        "id" => "two",
        "name" => "Two",
        "settings" => %{"message" => "Hello"}
      }
    ]
    @led [%{"op" => "add_pipe", "from" => "main", "to" => "after"}]

    test "is mended before the person is told that it is done", ctx do
      applies(ctx, @lost)
      says(ctx, "It is ready.")
      applies(ctx, @led)
      says(ctx, "It says hi, then hello.")

      answer = asked!(ctx, "Say hi, then hello.")

      assert %{state: :done, text: "It says hi, then hello."} = answer
      refute Enum.any?(answer.to_do, &EndAnswer.missing?/1)
      assert List.last(changed(answer)) == ~s(Added a pipe from "Main" to "After".)

      bodies = for _call <- 1..4, do: sent(ctx)
      assert bodies |> Enum.at(2) |> told() =~ "Nothing leads to"
      assert bodies |> Enum.at(3) |> told() =~ "Nothing leads to"
      refute bodies |> Enum.at(1) |> told() =~ "cannot be published"
    end

    test "is handed back twice at most, then the answer lists what is left", ctx do
      applies(ctx, @lost)
      for _time <- 1..3, do: says(ctx, "It is ready.")

      answer = asked!(ctx, "Say hi, then hello.")

      assert Enum.any?(answer.to_do, &EndAnswer.missing?/1)
      for _call <- 1..4, do: sent(ctx)
      refute_asked()
    end

    test "is left as it is when the answer asks the person something", ctx do
      applies(ctx, @lost)
      says(ctx, "Which of the two comes first?")
      asked!(ctx, "Say hi, then hello.")
      for _call <- 1..2, do: sent(ctx)
      refute_asked()
    end

    # What the model was sent, by the text of its own words of this message.
    defp sent(ctx) do
      port = ctx.stand_in.port
      assert_received {:ai_stand_in, ^port, seen}
      seen.body
    end

    defp told(body), do: body["messages"] |> inspect(limit: :infinity, printable_limit: :infinity)
  end

  describe "the talk" do
    test "is read and cleared by who may edit the workflow, and by nobody else", ctx do
      says(ctx, "Hello.")
      asked!(ctx, "Say hello.")

      editor =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      MishkaAutomation.add_member!(
        %{project_id: ctx.project.id, user_id: editor.id, role: :editor},
        opts(ctx)
      )

      viewer =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      MishkaAutomation.add_member!(
        %{project_id: ctx.project.id, user_id: viewer.id, role: :viewer},
        opts(ctx)
      )

      assert [_said, _answer] = Ash.read!(AssistantMessage, opts(ctx, editor))
      assert [] = Ash.read!(AssistantMessage, opts(ctx, viewer))

      assert {:error, _not_theirs} = Assistant.clear(ctx.page, viewer)
      assert :ok = Assistant.clear(ctx.page, editor)
      assert talk(ctx) == []
    end

    test "keeps an answer that works", ctx do
      {:ok, _working} = Assistant.ask(ctx.page, "Say hello.", ctx.admin)
      assert :ok = Assistant.clear(ctx.page, ctx.admin)
      assert [%{state: :working}] = talk(ctx)
    end

    test "goes with its workflow", ctx do
      says(ctx, "Hello.")
      asked!(ctx, "Say hello.")
      master = create_user_with_permissions!(["admin:dashboard:*"])
      workflow = Ash.get!(Workflow, ctx.workflow.id, action: :read_any, actor: master)
      {:ok, archived} = Scope.archive(workflow, master)
      :ok = Scope.destroy(archived, :destroy, master)

      assert Ash.read!(AssistantMessage, tenant: ctx.site.id, authorize?: false) == []
    end
  end

  test "a run that is not an answer's never has the door", ctx do
    {:ok, %{run_id: run_id}} = Assistant.ask(ctx.page, "Say hello.", ctx.admin)
    drain()

    assert {:error, error} =
             MishkaAutomation.Builder.Agent
             |> Ash.ActionInput.for_action(
               :apply,
               %{id: ctx.workflow.id, label: "Late", ops: [Enum.at(@monday, 3)]},
               actor: ctx.admin,
               tenant: ctx.site.id,
               context: %{shared: %{automation_origin: %{run_id: run_id}}}
             )
             |> Ash.run_action()

    assert unmarked(Exception.message(error)) =~ "only while it answers"
    assert step_ids(ctx.workflow) == []
  end

  test "step_types answers on the person's own site only", ctx do
    find = fn tenant ->
      Workflow
      |> Ash.ActionInput.for_action(:read_step_types, %{words: "web request"},
        actor: ctx.admin,
        tenant: tenant
      )
      |> Ash.run_action()
    end

    assert {:ok, %{step_types: [%{type: "http"} | _rest]}} = find.(ctx.site.id)
    assert {:error, %Ash.Error.Forbidden{}} = find.(create_site!().id)
  end

  describe "a wish the editor hands on" do
    test "is a message of the talk about that part, and starts its answer", ctx do
      applies(ctx, @monday)
      says(ctx, "Done.")
      asked!(ctx, "Every Monday collect the new posts.")
      {:ok, session} = DocumentSession.fetch(ctx.page.token)
      says(ctx, "It has a name now.")

      wish = %{text: "Fix this: The name says nothing.", node_id: "note", reason: :audit}
      assert :ok = AssistantTab.take(session, wish, ctx.admin)
      drain()

      assert [%{role: :assistant, text: "It has a name now."}, %{role: :person} = said | _before] =
               newest(ctx)

      assert said.text == "Fix this: The name says nothing."
      assert %{"step" => "note", "name" => "Note it"} = said.about
      assert Assistant.revisions(%{kind: ctx.page.kind, id: ctx.page.id}, ctx.site.id) == 1
    end

    test "names the rule of a finding and every part it holds for to the model", ctx do
      applies(ctx, [
        %{"op" => "add_group", "id" => "tell", "name" => "Tell them"},
        %{"op" => "add_step", "type" => "flow.log", "group" => "main", "id" => "one"},
        %{"op" => "add_step", "type" => "flow.log", "group" => "tell", "id" => "two"},
        %{"op" => "add_pipe", "from" => "main", "to" => "tell"}
      ])

      says(ctx, "Done.")
      asked!(ctx, "Build it.")
      {:ok, session} = DocumentSession.fetch(ctx.page.token)
      [%{id: pipe}] = session.document.edges
      %{id: start} = Enum.find(session.document.nodes, &(&1.type == "trigger"))
      says(ctx, "It is fixed.")

      targets = [container: "tell", edge: pipe, node: "two", node: start, node: "gone"]

      wish = %{
        text: "Fix this.",
        node_id: "two",
        rule: "some_rule",
        targets: targets,
        reason: :audit
      }

      assert :ok = AssistantTab.take(session, wish, ctx.admin)
      drain()

      told = last_prompt(ctx)

      for line <- [
            "The rule some_rule, which holds for:",
            "- group Tell them (tell)",
            "- pipe main → tell (#{pipe})",
            "(two)",
            "- start "
          ],
          do: assert(told =~ line)

      refute told =~ "gone"

      assert [_answer, %{about: %{"step" => "two", "rule" => "some_rule"}} | _before] =
               newest(ctx)
    end

    test "a wish about nothing, or about a part that is gone, is about all of it", ctx do
      {:ok, session} = DocumentSession.fetch(ctx.page.token)

      for id <- [nil, "gone"] do
        says(ctx, "It is fine.")
        wish = %{text: "Look at it.", node_id: id, reason: :audit}
        assert :ok = AssistantTab.take(session, wish, ctx.admin)
        drain()
        assert [_answer, %{about: nil} | _before] = newest(ctx)
      end
    end

    test "is refused in a sentence while an answer works, and nothing is kept", ctx do
      {:ok, session} = DocumentSession.fetch(ctx.page.token)
      says(ctx, "It is fine.")
      wish = %{text: "Look at it.", node_id: nil, reason: :audit}
      assert :ok = AssistantTab.take(session, wish, ctx.admin)

      assert {:error, sentence} = AssistantTab.take(session, wish, ctx.admin)
      assert sentence =~ "still works on the message before"
      assert [_answer, _said] = newest(ctx)
      drain()
    end

    test "is refused with what is missing once the Agent step is off", ctx do
      {:ok, session} = DocumentSession.fetch(ctx.page.token)

      StepTypeSwitch
      |> Ash.Changeset.for_create(:turn_off, %{key: "ai.agent", reason: "Not now"}, opts(ctx))
      |> Ash.create!()

      wish = %{text: "Look at it.", node_id: nil, reason: :audit}
      assert {:error, sentence} = AssistantTab.take(session, wish, ctx.admin)
      assert sentence =~ "turned off on this site"
      assert newest(ctx) == []
    end
  end
end
