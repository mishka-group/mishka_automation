# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.AIStepsWorkflowTest do
  @moduledoc """
  The one-call AI steps (#259) in workflows the real engine runs, against the stand-in provider
  (`MishkaAutomation.Test.AI`):

    * a support desk: Write with a model drafts a reply, Sort with a model sorts the message and
      the run takes the pipe of its label; Read fields with a model reads the order's fields,
      which a Log step and a Lua script read after it;
    * each call keeps one usage row tied to the run, the step's run row, the workflow and the
      project, its cost in the step's log line;
    * a refusal takes the `refused` pipe;
    * a job that crashes after the call and before the engine settles the step reads the step's
      saved answer: the model is asked once;
    * a slow-down parks the run on a timer wait, and the run goes on when it wakes; one on the
      second call of classify or extract keeps the first, billed answer over the wait, so the
      woken step asks only the second call and each billed call keeps one usage row; one after a
      skill's file was read keeps the read the same way (#283);
    * an Approval after an AI step shows the AI step's chips and evidence on its card;
    * a sandbox try writes the steps down with their samples, asking no model.

  The engine's jobs are drained in the test (`MishkaAutomation.Test.Engine.drain/1`).
  """
  # The step types and the stand-in's provider are plugins on global events.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Spend

  require Ash.Query

  alias MishkaAutomation.{Run, Usage, Wait}
  alias MishkaAutomation.Test.AI

  @labels [
    %{"key" => "refund", "means" => "The customer wants their money back."},
    %{"key" => "question", "means" => "The customer asks something else."}
  ]

  setup :automation_site

  # A test tagged `budget: true` gets the job's fallback and the prices of the budget gate's
  # tests: a step asking 100 tokens at most spends $1 at worst on the small model.
  setup ctx do
    stand_in = AI.stand_in!()

    prices =
      case ctx[:budget] do
        true -> %{"stand-in-small" => {"0", "10000"}, "stand-in-large" => {"0", "1000"}}
        _none -> %{"stand-in-small" => {Decimal.new(1), Decimal.new(5)}}
      end

    AI.provider!(stand_in,
      actor: ctx.admin,
      tenant: ctx.site.id,
      fallback: ctx[:budget] == true,
      prices: prices
    )

    %{stand_in: stand_in, follow: AI.follow_calls()}
  end

  defp step(id, type, settings),
    do: %{"id" => id, "type" => type, "name" => id, "settings" => settings}

  defp log(id, message), do: step(id, "flow.log", %{"message" => message})

  # Each step sits in its own group, so a path between two steps is a pipe between their groups.
  defp workflow!(ctx, steps, pipes) do
    draft = %{
      "meta" => %{"name" => "Support desk"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => Enum.map(steps, &%{"key" => &1["id"], "name" => &1["id"]}),
      "steps" => Enum.map(steps, &Map.put(&1, "group", &1["id"])),
      "pipes" => pipes
    }

    %{project_id: ctx.project.id, draft: draft}
    |> published_workflow!(opts(ctx))
    |> at_level!(4)
  end

  defp run!(ctx, workflow, input, attrs \\ %{}) do
    run = start_run!(Map.merge(%{workflow_id: workflow.id, input: input}, attrs), opts(ctx))
    drain()
    reload(ctx, run)
  end

  defp reload(ctx, run), do: Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false)

  defp usages(ctx, run) do
    Usage
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  defp desk!(ctx) do
    workflow!(
      ctx,
      [
        step("draft", "ai.generate", %{
          "instructions" => "You write short, kind replies.",
          "prompt" => "Reply to: {{input.message}}",
          "max_tokens" => 200
        }),
        step("sort", "ai.classify", %{"prompt" => "{{input.message}}", "labels" => @labels}),
        log("refund", "Refund: {{steps.draft.output.text}} ({{steps.sort.output.confidence}}%)"),
        log("question", "Question: {{steps.sort.output.why}}")
      ],
      [
        %{"from" => "draft", "to" => "sort"},
        %{"from" => "sort", "to" => "refund", "on" => "refund"},
        %{"from" => "sort", "to" => "question", "on" => "question"}
      ]
    )
  end

  # The desk with a drafted reply and a "refund" answer, run to its end.
  defp desk_run!(ctx) do
    AI.expect_call(
      ctx.stand_in,
      {:text, "We are sorry, a refund is on its way.", usage: %{in: 30, out: 9}}
    )

    AI.expect_call(
      ctx.stand_in,
      {:object, %{"label" => "refund", "why" => "They want money back.", "confidence" => 88}}
    )

    run = run!(ctx, desk!(ctx), %{"message" => "I want my money back."})
    {run, Map.new(step_runs(run, opts(ctx)), &{&1.step_id, &1.id})}
  end

  test "generate, then classify, then the pipe of its label", ctx do
    {run, _step_runs} = desk_run!(ctx)

    assert run.state == :succeeded
    steps = run.data["steps"]
    assert steps["draft"]["output"]["text"] == "We are sorry, a refund is on its way."
    assert steps["sort"]["outcome"] == "refund"
    assert steps["sort"]["output"]["label"] == "refund"
    assert Map.has_key?(steps, "refund")
    refute Map.has_key?(steps, "question")

    %{headers: headers} = AI.assert_asked(ctx.stand_in)
    assert headers["x-api-key"]
    assert %{body: %{"output_config" => _format}} = AI.assert_asked(ctx.stand_in)
  end

  test "each call keeps a usage row of its run, step run, workflow, project and person", ctx do
    {run, step_runs} = desk_run!(ctx)

    assert [draft, sort] = usages(ctx, run)
    assert {draft.step_run_id, sort.step_run_id} == {step_runs["draft"], step_runs["sort"]}
    assert draft.workflow_id == run.workflow_id
    assert draft.project_id == ctx.project.id
    assert draft.key == "#{run.id}:draft:1:1:0:0"
    assert draft.started_by_id == ctx.admin.id
    assert {draft.tokens_in, draft.tokens_out} == {30, 9}
    assert Decimal.equal?(draft.cost, Decimal.div(Decimal.new(30 + 45), Decimal.new(1_000_000)))
  end

  test "each call writes a model line in its step's log: the model, the tokens and the cost",
       ctx do
    {run, step_runs} = desk_run!(ctx)

    lines =
      MishkaAutomation.RunEvent
      |> Ash.Query.filter(run_id == ^run.id and kind == "model_call")
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)
      |> Enum.filter(&(&1.step_run_id == step_runs["draft"]))

    assert [line] = lines
    assert line.message =~ "stand-in-small" and line.message =~ "$0.000075"
    assert %{"model" => "stand-in-small", "tokens_in" => 30, "tokens_out" => 9} = line.meta
    assert MishkaAutomation.Run.Log.source_of(line.kind) == :model
  end

  defp model_lines(ctx, run) do
    MishkaAutomation.RunEvent
    |> Ash.Query.filter(run_id == ^run.id and kind == "model_call")
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    |> Enum.map(& &1.message)
  end

  defp budgeted_draft!(ctx) do
    workflow!(
      ctx,
      [
        "draft"
        |> step("ai.generate", %{"prompt" => "x", "max_tokens" => 100})
        |> Map.put("retry", %{"max_attempts" => 3})
      ],
      []
    )
  end

  @tag budget: true
  test "a call the budget gate holds waits for room, with no retry and no call", ctx do
    budget!(ctx.site, cap: 10)
    usage!(ctx.site, cost: "9.50")

    run = run!(ctx, budgeted_draft!(ctx), %{})

    assert run.state == :waiting
    assert [%{attempt: 1, state: :waiting}] = step_runs(run, opts(ctx))
    refute_received {:ai_stand_in, _port, _seen}
    assert usages(ctx, run) == []
  end

  @tag budget: true
  test "at a budget's warning line the step runs on the cheaper model and its model line says so",
       ctx do
    budget!(ctx.site, cap: 10)
    usage!(ctx.site, cost: "7.50")
    AI.expect_call(ctx.stand_in, {:text, "Hi", usage: %{in: 10, out: 50}})

    run = run!(ctx, budgeted_draft!(ctx), %{})

    assert run.state == :succeeded
    output = run.data["steps"]["draft"]["output"]
    assert output["model"] == "stand-in-large"
    assert output["fell_back"]["why"] == "budget"
    assert output["fell_back"]["said"] =~ "The cheaper model was used"
    assert [line] = model_lines(ctx, run)
    assert line =~ "The cheaper model was used"
  end

  test "an extract step naming a shape no extension offers is refused when published", ctx do
    assert_raise Ash.Error.Invalid,
                 ~r/Step read: No installed extension offers.*No\.Such\.Shape/,
                 fn ->
                   workflow!(
                     ctx,
                     [step("read", "ai.extract", %{"prompt" => "x", "shape" => "No.Such.Shape"})],
                     []
                   )
                 end
  end

  test "a label of the step that is not one of its pipes' outcomes is refused when published",
       ctx do
    assert_raise Ash.Error.Invalid, ~r/never ends with.*angry.*refund, question, unsure/, fn ->
      workflow!(
        ctx,
        [
          step("sort", "ai.classify", %{"prompt" => "x", "labels" => @labels}),
          log("done", "done")
        ],
        [%{"from" => "sort", "to" => "done", "on" => "angry"}]
      )
    end
  end

  test "a refusal takes the refused pipe", ctx do
    AI.expect_call(ctx.stand_in, :refusal)

    workflow =
      workflow!(
        ctx,
        [
          step("draft", "ai.generate", %{"prompt" => "x"}),
          log("told", "Refused: {{steps.draft.output.why}}")
        ],
        [%{"from" => "draft", "to" => "told", "on" => "refused"}]
      )

    run = run!(ctx, workflow, %{})
    assert run.state == :succeeded
    assert run.data["steps"]["draft"]["outcome"] == "refused"
    assert Map.has_key?(run.data["steps"], "told")
  end

  @tag :capture_log
  test "a crash between the call and the step's settle asks the model once", ctx do
    AI.expect_call(ctx.stand_in, {:text, "Once."})

    workflow =
      workflow!(
        ctx,
        [
          step("draft", "ai.generate", %{"prompt" => "x"}),
          log("after", "{{steps.draft.output.text}}")
        ],
        [
          %{"from" => "draft", "to" => "after"}
        ]
      )

    run = start_run!(%{workflow_id: workflow.id, input: %{}}, opts(ctx))

    :ok = crash_after_step(run, ctx.admin)
    drain()

    run = reload(ctx, run)
    assert run.state == :succeeded
    assert run.data["steps"]["draft"]["output"]["text"] == "Once."

    port = ctx.stand_in.port
    assert_received {:ai_stand_in, ^port, _first}
    refute_received {:ai_stand_in, ^port, _second}
    assert [_one] = usages(ctx, run)
  end

  # The run's open timer wait ends, as if its time had come, and the woken run is drained.
  defp wake!(ctx, run) do
    wait =
      Enum.find(
        Ash.read!(Wait, tenant: ctx.site.id, authorize?: false),
        &(&1.run_id == run.id and &1.state == :open)
      )

    assert wait.kind == :timer

    wait
    |> Ash.Changeset.for_update(:expire, %{},
      tenant: ctx.site.id,
      context: %{private: %{ash_oban?: true}},
      authorize?: false
    )
    |> Ash.update!()

    drain()
    reload(ctx, run)
  end

  test "a slow-down parks the run on a timer wait, and it goes on when the wait ends", ctx do
    AI.expect_call(ctx.stand_in, {:status, 429, [{"retry-after", "7"}]})
    AI.expect_call(ctx.stand_in, {:text, "After the wait."})

    workflow = workflow!(ctx, [step("draft", "ai.generate", %{"prompt" => "x"})], [])
    run = run!(ctx, workflow, %{})

    assert run.state == :waiting

    run = wake!(ctx, run)
    assert run.state == :succeeded
    assert run.data["steps"]["draft"]["output"]["text"] == "After the wait."
  end

  # A step whose first answer does not fit, whose second call is asked to slow down, and whose
  # second call answers after the wait: three requests, two the provider billed.
  defp billed_over_a_wait!(ctx, step, first, last) do
    AI.expect_call(ctx.stand_in, {:object, first})
    AI.expect_call(ctx.stand_in, {:status, 429, [{"retry-after", "7"}]})
    AI.expect_call(ctx.stand_in, {:object, last})

    run = run!(ctx, workflow!(ctx, [step], []), %{"message" => "I want my money back."})
    assert run.state == :waiting
    run = wake!(ctx, run)

    asked = for _call <- 1..3, do: AI.assert_asked(ctx.stand_in)
    port = ctx.stand_in.port
    refute_received {:ai_stand_in, ^port, _fourth}

    {run, asked}
  end

  test "a slow-down on classify's second call keeps the first answer: the woken step asks only the second",
       ctx do
    sort = step("sort", "ai.classify", %{"prompt" => "{{input.message}}", "labels" => @labels})

    {run, [first, _slowed, after_wait]} =
      billed_over_a_wait!(
        ctx,
        sort,
        %{"label" => "angry", "why" => "?", "confidence" => 5},
        %{"label" => "refund", "why" => "Money back.", "confidence" => 90}
      )

    assert run.state == :succeeded, inspect(run.error)
    assert run.data["steps"]["sort"]["outcome"] == "refund"

    assert [%{"role" => "user"}] = first.body["messages"]

    assert [_user, %{"role" => "assistant", "content" => answered}, %{"role" => "user"}] =
             after_wait.body["messages"]

    assert inspect(answered) =~ "angry"

    assert ["#{run.id}:sort:1:1:0:0", "#{run.id}:resume:sort:1:1:1:0"] ==
             Enum.map(usages(ctx, run), & &1.key)

    [one, two] = usages(ctx, run)
    output = run.data["steps"]["sort"]["output"]
    assert output["usage"]["tokens_in"] == one.tokens_in + two.tokens_in
    assert length(model_lines(ctx, run)) == 2
  end

  test "a slow-down on extract's second call keeps the first answer: one usage row a billed call",
       ctx do
    read =
      step("read", "ai.extract", %{
        "prompt" => "{{input.message}}",
        "fields" => [%{"name" => "total", "kind" => "number"}]
      })

    {run, [_first, _slowed, after_wait]} =
      billed_over_a_wait!(ctx, read, %{"total" => "a lot"}, %{"total" => 42.5})

    assert run.state == :succeeded, inspect(run.error)
    assert %{"total" => 42.5} = run.data["steps"]["read"]["output"]
    assert [_user, %{"role" => "assistant"}, %{"role" => "user"}] = after_wait.body["messages"]

    assert ["#{run.id}:read:1:1:0:0", "#{run.id}:resume:read:1:1:1:0"] ==
             Enum.map(usages(ctx, run), & &1.key)
  end

  describe "a slow-down after a skill's file was read" do
    setup ctx do
      skill_md =
        "---\nname: desk-rules\ndescription: How the desk answers.\n---\nBe short. See examples/good.md."

      %{
        files: [
          %{path: "SKILL.md", text: skill_md},
          %{path: "examples/good.md", text: "Your order is on its way."}
        ]
      }
      |> MishkaAutomation.create_skill!(opts(ctx))
      |> MishkaAutomation.skill_go_live!(1, %{confirm: true}, opts(ctx))

      :ok
    end

    # Runs one step over a slow-down's wait; `turns` are what the provider answers, the 429 among
    # them. Answers the finished run and the messages of every request.
    defp over_a_wait!(ctx, step, turns) do
      for turn <- turns, do: AI.expect_call(ctx.stand_in, turn)
      step = put_in(step, ["settings", "skills"], ["desk-rules"])

      run = run!(ctx, workflow!(ctx, [step], []), %{"message" => "I want my money back."})
      assert run.state == :waiting
      run = wake!(ctx, run)
      assert run.state == :succeeded, inspect(run.error)

      asked = for _turn <- turns, do: AI.assert_asked(ctx.stand_in).body["messages"]
      port = ctx.stand_in.port
      refute_received {:ai_stand_in, ^port, _more}

      assert [%{files_read: ["examples/good.md"]}] =
               MishkaAutomation.SkillUse
               |> Ash.Query.filter(run_id == ^run.id)
               |> Ash.read!(tenant: ctx.site.id, authorize?: false)

      {run, asked}
    end

    defp good,
      do:
        {:tool_call, "read_skill_file", %{"skill" => "desk-rules", "path" => "examples/good.md"}}

    defp slow, do: {:status, 429, [{"retry-after", "7"}]}

    # The step's `usage` is every billed turn's, each kept once.
    defp assert_billed(ctx, run, id, keys) do
      rows = usages(ctx, run)
      assert keys == Enum.map(rows, & &1.key)
      usage = run.data["steps"][id]["output"]["usage"]
      assert usage["tokens_in"] == Enum.sum_by(rows, & &1.tokens_in)
      assert usage["tokens_out"] == Enum.sum_by(rows, & &1.tokens_out)
    end

    test "Write with a model goes on after the read: three asks, two rows", ctx do
      draft = step("draft", "ai.generate", %{"prompt" => "{{input.message}}"})
      {run, [_read, slowed, woken]} = over_a_wait!(ctx, draft, [good(), slow(), {:text, "Yes."}])

      assert run.data["steps"]["draft"]["output"]["text"] == "Yes."
      assert woken == slowed
      assert inspect(woken) =~ "Your order is on its way."

      assert_billed(ctx, run, "draft", [
        "#{run.id}:draft:1:1:0:0",
        "#{run.id}:resume:draft:1:1:1:0"
      ])
    end

    test "Read fields' second ask goes on after its read, the first answer kept", ctx do
      read =
        step("read", "ai.extract", %{
          "prompt" => "{{input.message}}",
          "fields" => [%{"name" => "total", "kind" => "number"}]
        })

      {run, [_first, _read, slowed, woken]} =
        over_a_wait!(ctx, read, [
          {:object, %{"total" => "a lot"}},
          good(),
          slow(),
          {:object, %{"total" => 42.5}}
        ])

      assert run.data["steps"]["read"]["output"]["total"] == 42.5
      assert woken == slowed
      again = 1 + MishkaAutomation.AI.Skills.most_reads()

      assert_billed(
        ctx,
        run,
        "read",
        [
          "#{run.id}:read:1:1:0:0",
          "#{run.id}:read:1:1:#{again}:0",
          "#{run.id}:resume:read:1:1:#{again + 1}:0"
        ]
      )
    end

    test "Sort with a model keeps a first answer that read a file, and asks only the second",
         ctx do
      sort = step("sort", "ai.classify", %{"prompt" => "{{input.message}}", "labels" => @labels})

      {run, [_read, _first, slowed, woken]} =
        over_a_wait!(ctx, sort, [good(), miss(), slow(), refund()])

      assert run.data["steps"]["sort"]["outcome"] == "refund"
      assert woken == slowed
      again = 1 + MishkaAutomation.AI.Skills.most_reads()

      assert_billed(
        ctx,
        run,
        "sort",
        [
          "#{run.id}:sort:1:1:0:0",
          "#{run.id}:sort:1:1:1:0",
          "#{run.id}:resume:sort:1:1:#{again}:0"
        ]
      )
    end
  end

  defp keys(ctx, run), do: Enum.map(usages(ctx, run), & &1.key)

  defp miss, do: {:object, %{"label" => "angry", "why" => "?", "confidence" => 5}}
  defp refund, do: {:object, %{"label" => "refund", "why" => "Money back.", "confidence" => 90}}

  defp tried_twice!(ctx, settings) do
    sort =
      "sort"
      |> step(
        "ai.classify",
        Map.merge(%{"prompt" => "{{input.message}}", "labels" => @labels}, settings)
      )
      |> Map.put("retry", %{"max_attempts" => 2, "backoff_seconds" => 1})

    workflow!(ctx, [sort], [])
  end

  defp refute_asked_more(ctx) do
    port = ctx.stand_in.port
    refute_received {:ai_stand_in, ^port, _more}
  end

  @tag :capture_log
  test "a classify try whose two answers do not fit is tried again: four billed calls keep four rows, and a crash replay adds none",
       ctx do
    for turn <- [miss(), miss(), miss(), refund()], do: AI.expect_call(ctx.stand_in, turn)

    run =
      start_run!(
        %{
          workflow_id: tried_twice!(ctx, %{"unsure" => false}).id,
          input: %{"message" => "Money"}
        },
        opts(ctx)
      )

    :ok = crash_after_step(run, ctx.admin)
    drain()

    run = reload(ctx, run)
    assert run.state == :waiting
    assert keys(ctx, run) == ["#{run.id}:sort:1:1:0:0", "#{run.id}:sort:1:1:1:0"]

    run = wake!(ctx, run)
    assert run.state == :succeeded, inspect(run.error)
    assert run.data["steps"]["sort"]["outcome"] == "refund"

    for _call <- 1..4, do: AI.assert_asked(ctx.stand_in)
    refute_asked_more(ctx)

    assert keys(ctx, run) == [
             "#{run.id}:sort:1:1:0:0",
             "#{run.id}:sort:1:1:1:0",
             "#{run.id}:sort:1:2:0:0",
             "#{run.id}:sort:1:2:1:0"
           ]
  end

  @tag :capture_log
  test "a second slow-down after a wake fails the try, and the next try's billed call keeps its own row",
       ctx do
    AI.expect_call(ctx.stand_in, miss())
    AI.expect_call(ctx.stand_in, {:status, 429, [{"retry-after", "7"}]})
    AI.expect_call(ctx.stand_in, {:status, 429, [{"retry-after", "7"}]})
    AI.expect_call(ctx.stand_in, refund())

    run = run!(ctx, tried_twice!(ctx, %{}), %{"message" => "I want my money back."})
    assert run.state == :waiting

    run = wake!(ctx, run)
    assert run.state == :waiting
    assert Enum.any?(step_runs(run, opts(ctx)), &(&1.attempt == 1 and &1.state == :failed))

    run = wake!(ctx, run)
    assert run.state == :succeeded, inspect(run.error)
    assert run.data["steps"]["sort"]["outcome"] == "refund"

    for _call <- 1..4, do: AI.assert_asked(ctx.stand_in)
    refute_asked_more(ctx)

    assert keys(ctx, run) == ["#{run.id}:sort:1:1:0:0", "#{run.id}:sort:1:2:0:0"]
  end

  test "the items of a for-each group each keep their call's usage row", ctx do
    AI.expect_call(ctx.stand_in, refund())
    AI.expect_call(ctx.stand_in, refund())

    sort =
      "sort"
      |> step("ai.classify", %{"prompt" => "{{item.message}}", "labels" => @labels})
      |> Map.put("group", "each")

    draft = %{
      "meta" => %{"name" => "Every message"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [
        %{
          "key" => "each",
          "name" => "Each",
          "mode" => "for_each",
          "rules" => %{"items" => "input.messages", "lane" => "item"}
        }
      ],
      "steps" => [sort],
      "pipes" => []
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))
      |> at_level!(4)

    run =
      run!(ctx, workflow, %{
        "messages" => [%{"message" => "Money back"}, %{"message" => "Refund me"}]
      })

    assert run.state == :succeeded, inspect(run.error)
    keys = ctx |> keys(run) |> Enum.sort()
    assert [_, _] = keys
    assert Enum.all?(keys, &String.starts_with?(&1, "#{run.id}:g1:"))
    assert keys |> MapSet.new() |> MapSet.size() == 2
  end

  test "extract reads the order's fields, which a Log step and a Lua script read after it", ctx do
    AI.expect_call(ctx.stand_in, {:object, %{"order" => "A-17", "total" => 42.5}})

    workflow =
      workflow!(
        ctx,
        [
          step("read", "ai.extract", %{
            "prompt" => "{{input.mail}}",
            "fields" => [
              %{"name" => "order", "kind" => "text"},
              %{"name" => "total", "kind" => "number"}
            ]
          }),
          step("sum", "script.lua", %{
            "code" =>
              "local read = input().steps.read.output\nreturn { line = read.order .. ' pays ' .. read.total }"
          }),
          log("said", "{{steps.read.output.order}}")
        ],
        [%{"from" => "read", "to" => "sum"}, %{"from" => "sum", "to" => "said"}]
      )

    run = run!(ctx, workflow, %{"mail" => "Order A-17, 42.50 to pay."})

    assert run.state == :succeeded, inspect(run.error)
    assert %{"order" => "A-17", "total" => 42.5} = run.data["steps"]["read"]["output"]
    assert run.data["steps"]["sum"]["output"]["result"]["line"] =~ "A-17 pays 42.5"
  end

  test "an Approval after an AI step shows its chips and evidence on the card", ctx do
    AI.expect_call(
      ctx.stand_in,
      {:object, %{"label" => "refund", "why" => "They want money back.", "confidence" => 40}}
    )

    workflow =
      workflow!(
        ctx,
        [
          step("sort", "ai.classify", %{"prompt" => "{{input.message}}", "labels" => @labels}),
          step("ask", "approval", %{
            "prompt" => "Refund {{input.order}}?",
            "answered_by" => ["role:publisher"]
          })
        ],
        [%{"from" => "sort", "to" => "ask", "on" => "refund"}]
      )

    run = run!(ctx, workflow, %{"message" => "Money back", "order" => 9})
    assert run.state == :waiting

    wait =
      Enum.find(Ash.read!(Wait, tenant: ctx.site.id, authorize?: false), &(&1.run_id == run.id))

    card = wait.decision

    assert "refund" in card["chips"]
    assert "stand-in-small" in card["chips"]
    assert Enum.any?(card["proof"], &(&1["text"] == "Label" and &1["tone"] == "warn"))
    assert card["look"]["text"] == "They want money back."
  end

  test "a sandbox try writes the AI steps down with their samples and asks no model", ctx do
    run = run!(ctx, desk!(ctx), %{"message" => "Refund me"}, %{sandbox: true})

    assert run.state == :succeeded
    assert %{"recorded" => true, "sample" => true} = run.data["steps"]["draft"]["output"]
    assert run.data["steps"]["sort"]["outcome"] == "refund"
    assert Map.has_key?(run.data["steps"], "refund")
    refute_received {:ai_stand_in, _port, _seen}
    assert usages(ctx, run) == []
  end
end
