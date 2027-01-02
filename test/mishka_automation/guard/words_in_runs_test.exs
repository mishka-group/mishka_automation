# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Guard.WordsInRunsTest do
  @moduledoc """
  The marks of words from outside in real runs (#389): the engine keeps them through storing, a retry, a
  loop, a for-each, a group at once, another workflow, a signal, a CMS event, a gathering start, a run in
  memory and a run started again, and a step whose type says nothing of them hands them on.
  """
  # The engine's jobs and the plugin events are every test's.
  use MishkaAutomation.Test.Case, async: false
  use ExUnitProperties

  alias MishkaAutomation.{API, Memory, Run, StepRun, Trigger}
  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Guard.Said
  alias MishkaAutomation.Resources.Actions.SignalTriggers
  alias MishkaAutomation.Test.Work
  alias MishkaAutomation.Triggers.Events

  require Ash.Query

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)
    Work.reset()
  end

  setup :automation_site

  @nina %{"door" => "start", "writer" => "Nina", "step" => nil}

  defp step(id, type, settings, more \\ %{}),
    do:
      Map.merge(
        %{"id" => id, "group" => "g", "type" => type, "name" => id, "settings" => settings},
        more
      )

  defp text(id, path), do: step(id, "data.transform", %{"set" => %{"x" => "{{#{path}}}"}})

  defp flow!(ctx, steps, more \\ %{}) do
    draft =
      Map.merge(
        %{
          "meta" => %{"name" => "Marks"},
          "triggers" => [%{"type" => "manual"}],
          "groups" => [%{"key" => "g", "name" => "G"}],
          "steps" => steps
        },
        more
      )

    published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
  end

  defp start!(ctx, workflow, input, words \\ {:outside, "Nina"}) do
    {:ok, run} = API.start_run(ctx.site.id, ctx.admin, workflow.id, input, words: words)
    drain(scheduled: true)
    MishkaAutomation.get_run!(run.id, opts(ctx))
  end

  defp touched(ctx, run) do
    StepRun
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read!(opts(ctx))
    |> Map.new(&{&1.step_id, &1.touched})
  end

  defp engine(ctx), do: [tenant: ctx.site.id, context: %{private: %{ash_oban?: true}}]

  defp waits(ctx, run),
    do: MishkaAutomation.Wait |> Ash.Query.filter(run_id == ^run.id) |> Ash.read!(opts(ctx))

  defp trigger(ctx, workflow),
    do: Trigger |> Ash.Query.filter(workflow_id == ^workflow.id) |> Ash.read_one!(opts(ctx))

  defp runs_of(ctx, workflow),
    do: Run |> Ash.Query.filter(workflow_id == ^workflow.id) |> Ash.read!(opts(ctx))

  test "an ordinary run keeps no mark anywhere", ctx do
    run =
      start!(
        ctx,
        flow!(ctx, [text("a", "input.text"), text("b", "steps.a.output.x")]),
        %{"text" => "Hi"},
        nil
      )

    assert run.state == :succeeded
    refute Map.has_key?(run.data, "touched")
    assert run.data["steps"]["a"] |> Map.keys() |> Enum.sort() == ["outcome", "output"]
    assert touched(ctx, run) == %{"a" => [], "b" => []}
  end

  test "the marks cost a run no query", ctx do
    workflow = flow!(ctx, for(n <- 1..3, do: text("s#{n}", "input.text")))
    read = fn words -> queries(fn -> start!(ctx, workflow, %{"text" => "Hi"}, words) end) end
    read.(nil)

    {own, asked} = read.(nil)
    {run, with_marks} = read.({:outside, "Nina"})
    assert own.state == :succeeded and run.state == :succeeded
    assert Enum.frequencies(with_marks) == Enum.frequencies(asked)
  end

  test "a step whose type says nothing of its words hands the mark on, through a retry too",
       ctx do
    workflow =
      flow!(ctx, [
        step("own", "data.transform", %{"set" => %{"x" => "ours"}}),
        step("work", "test.work", %{}, %{
          "retry" => %{"max_attempts" => 2, "backoff_seconds" => 1}
        }),
        text("after", "steps.work.output.step")
      ])

    run = start!(ctx, workflow, %{"text" => "Hi", "fail_once" => ["work"]})
    assert [%{purpose: :retry} = wait] = waits(ctx, run)
    wait |> Ash.Changeset.for_update(:expire, %{}, engine(ctx)) |> Ash.update!()
    drain()

    run = MishkaAutomation.get_run!(run.id, opts(ctx))
    assert run.state == :succeeded
    assert run.data["touched"] == %{"input" => [@nina]}
    assert %{"own" => [], "work" => [@nina], "after" => [@nina]} = touched(ctx, run)
  end

  test "a typed answer ends the mark, for that field alone", ctx do
    workflow =
      flow!(ctx, [
        step("check", "condition", %{"rules" => [%{"path" => "input.text", "op" => "not_empty"}]}),
        text("yes", "steps.check.output.holds"),
        text("all", "steps.check.output")
      ])

    run = start!(ctx, workflow, %{"text" => "Hi"})
    assert %{"check" => [@nina], "yes" => [], "all" => [@nina]} = touched(ctx, run)
  end

  test "a loop hands on the marks of each round", ctx do
    workflow =
      flow!(
        ctx,
        [
          step("ask", "data.transform", %{
            "set" => %{"x" => "{{input.text}} {{steps.ask.output.x}}"}
          }),
          Map.put(text("pick", "steps.ask.rounds"), "group", "pick")
        ],
        %{
          "groups" => [%{"key" => "g", "name" => "G"}, %{"key" => "pick", "name" => "Pick"}],
          "pipes" => [
            %{
              "from" => "g",
              "to" => "g",
              "kind" => "loop",
              "max_visits" => 2,
              "at_cap" => "pipe",
              "keep_rounds" => true,
              "condition" => %{
                "value" => "steps.ask.outcome",
                "is" => "eq",
                "compared_with" => "ok"
              }
            },
            %{"from" => "g", "to" => "pick"}
          ]
        }
      )

    run = start!(ctx, workflow, %{"text" => "Hi"})

    assert [%{"touched" => [@nina]}, %{"touched" => [@nina]}] = run.data["steps"]["ask"]["rounds"]
    assert touched(ctx, run)["pick"] == [@nina]
  end

  for {way, tries} <- [chunks: 1, branches: 2] do
    test "a for-each's items and its join keep the mark (#{way})", ctx do
      retry = %{"retry" => %{"max_attempts" => unquote(tries)}}
      body = Map.put(step("each_one", "test.work", %{}, retry), "group", "each")
      said = Map.put(text("said", "item.name"), "group", "each")
      after_it = Map.put(text("after", "steps.each__join.output"), "group", "after")

      workflow =
        flow!(ctx, [body, said, after_it], %{
          "groups" => [
            %{
              "key" => "each",
              "name" => "Each",
              "mode" => "for_each",
              "rules" => %{"items" => "input.items"}
            },
            %{"key" => "after", "name" => "After"}
          ],
          "pipes" => [%{"from" => "each", "to" => "after"}]
        })

      run = start!(ctx, workflow, %{"items" => [%{"name" => "A"}, %{"name" => "B"}]})

      assert run.state == :succeeded
      assert run.data["steps"]["each__join"]["touched"] == [@nina]
      assert touched(ctx, run)["after"] == [@nina]
    end
  end

  test "each way at the same time keeps its own mark, and they come together where the ways meet",
       ctx do
    in_group = fn step, group -> Map.put(step, "group", group) end

    workflow =
      flow!(
        ctx,
        [
          step("own", "data.transform", %{"set" => %{"x" => "ours"}}),
          in_group.(text("outside", "input.text"), "a"),
          in_group.(text("ours", "steps.own.output.x"), "b"),
          in_group.(text("after_outside", "steps.outside.output.x"), "meet"),
          in_group.(text("after_ours", "steps.ours.output.x"), "meet"),
          in_group.(text("after_both", "steps.g__ways__join.output"), "meet")
        ],
        %{
          "groups" => for(key <- ~w(g a b meet), do: %{"key" => key, "name" => key}),
          "pipes" => [
            %{"from" => "g", "to" => "a", "kind" => "split"},
            %{"from" => "g", "to" => "b", "kind" => "split"},
            %{"from" => "a", "to" => "meet"},
            %{"from" => "b", "to" => "meet"}
          ]
        }
      )

    run = start!(ctx, workflow, %{"text" => "Hi"})
    assert run.state == :succeeded

    assert %{
             "outside" => [@nina],
             "ours" => [],
             "after_outside" => [@nina],
             "after_ours" => [],
             "after_both" => [@nina]
           } = touched(ctx, run)
  end

  test "the branches of a group at once hand their marks to what follows", ctx do
    workflow =
      flow!(
        ctx,
        [
          text("one", "input.text"),
          step("two", "data.transform", %{"set" => %{"x" => "ours"}}),
          Map.put(text("after", "steps.one.output.x"), "group", "after"),
          Map.put(text("ours", "steps.two.output.x"), "group", "after")
        ],
        %{
          "groups" => [
            %{"key" => "g", "name" => "G", "mode" => "together"},
            %{"key" => "after", "name" => "After"}
          ],
          "pipes" => [%{"from" => "g", "to" => "after"}]
        }
      )

    run = start!(ctx, workflow, %{"text" => "Hi"})
    assert %{"after" => [@nina], "ours" => []} = touched(ctx, run)
  end

  test "another workflow is handed the marks and hands its own back", ctx do
    child = flow!(ctx, [text("said", "input.text")])

    parent =
      flow!(ctx, [
        step("sub", "flow.subflow", %{
          "workflow_id" => child.id,
          "input" => %{"text" => "{{input.text}}"}
        }),
        text("after", "steps.sub.output")
      ])

    clean =
      flow!(ctx, [
        step("sub", "flow.subflow", %{"workflow_id" => child.id, "input" => %{"text" => "ours"}}),
        text("after", "steps.sub.output")
      ])

    run = start!(ctx, parent, %{"text" => "Hi"})
    assert [%{data: %{"touched" => %{"input" => [@nina]}}}] = runs_of(ctx, child)
    assert %{"sub" => [@nina], "after" => [@nina]} = touched(ctx, run)

    assert touched(ctx, start!(ctx, clean, %{"text" => "Hi"})) == %{"sub" => [], "after" => []}
  end

  test "a signal and a CMS event a marked step causes start runs with its marks", ctx do
    heard =
      flow!(ctx, [text("said", "input.text")], %{
        "triggers" => [%{"type" => "signal", "settings" => %{"name" => "order.paid"}}]
      })

    sends =
      flow!(ctx, [
        step("send", "signal", %{"name" => "order.paid", "data" => %{"text" => "{{input.text}}"}})
      ])

    start!(ctx, sends, %{"text" => "Hi"})
    assert [%{data: %{"touched" => %{"input" => [@nina]}}}] = runs_of(ctx, heard)

    start!(ctx, sends, %{"text" => "Hi"}, nil)

    assert ctx |> runs_of(heard) |> Enum.map(&Map.has_key?(&1.data, "touched")) |> Enum.sort() ==
             [false, true]

    told =
      flow!(ctx, [text("said", "input.title")], %{
        "triggers" => [
          %{"type" => "event", "settings" => %{"event" => "blog:blog_post:after_publish"}}
        ]
      })

    origin =
      Origin.marked(%{workflow_id: sends.id, run_id: Ash.UUID.generate(), depth: 0}, [@nina])

    post = %{id: Ash.UUID.generate(), site_id: ctx.site.id, title: "Hallo"}

    assert Events.heard("blog:blog_post:after_publish", post, %{
             site_id: ctx.site.id,
             origin: origin
           }) == 1

    drain()

    assert [%{data: %{"touched" => %{"input" => [@nina]}}}] = runs_of(ctx, told)
  end

  test "an extension that sends a signal says whose words it holds", ctx do
    heard =
      flow!(ctx, [text("said", "input.text")], %{
        "triggers" => [%{"type" => "signal", "settings" => %{"name" => "mail.came"}}]
      })

    assert SignalTriggers.signal(ctx.site.id, "mail.came", %{"text" => "Hi"},
             words: {:outside, "Nina"}
           ) == 1

    drain()

    assert [%{data: %{"touched" => %{"input" => [%{"door" => "signal", "writer" => "Nina"}]}}}] =
             runs_of(ctx, heard)
  end

  test "a webhook's words are from outside",
       ctx do
    %{workflow: workflow} =
      live_workflow(%{"type" => "webhook", "settings" => %{}}, site: ctx.site, admin: ctx.admin)

    webhook =
      MishkaAutomation.Trigger
      |> Ash.Query.filter(workflow_id == ^workflow.id)
      |> Ash.read_one!(opts(ctx))

    {:ok, _signal} =
      MishkaAutomation.fire_trigger(webhook, %{payload: %{"text" => "Hi"}},
        tenant: ctx.site.id,
        authorize?: false
      )

    assert [%{data: %{"touched" => %{"input" => [%{"door" => "webhook"}]}}}] =
             runs_of(ctx, workflow)
  end

  test "a start that gathers keeps the marks of its events, and a form's words are from outside",
       ctx do
    event = "page:form:submitted"

    %{workflow: workflow} =
      live_workflow(%{"type" => "event", "settings" => %{"event" => event, "gather" => true}},
        site: ctx.site,
        admin: ctx.admin
      )

    for name <- ["Nina", "Omar"] do
      sent = %{
        id: Ash.UUID.generate(),
        site_id: ctx.site.id,
        form: "contact",
        values: %{name: name}
      }

      assert Events.heard(event, sent, %{site_id: ctx.site.id}) == 1
    end

    drain(scheduled: true)

    assert [%{gathered: 2, data: %{"touched" => %{"input" => [%{"door" => "event"}]}}}] =
             runs_of(ctx, workflow)
  end

  test "an event is from outside when a visitor did it or may have made what it changed", ctx do
    marks = &Events.touched(&1, &2, %{site_id: ctx.site.id, actor: &3})
    visitor = create_user!(site_id: ctx.site.id)
    page = %MishkaCmsCore.Runtime.Page{site_id: ctx.site.id}

    assert marks.("cms_core:page:after_create", page, ctx.admin) == []
    assert marks.("cms_core:page:after_update", page, ctx.admin) == []
    assert marks.("cms_core:page:after_create", page, nil) == []

    assert [%{"door" => "event", "writer" => "" <> _name}] =
             marks.("cms_core:page:after_create", page, visitor)

    joined = %MishkaCmsCore.Accounts.User{site_id: ctx.site.id}
    register = "cms_core:user:after_register_with_password"
    assert [%{"door" => "event", "writer" => nil}] = marks.(register, joined, nil)
    assert marks.(register, joined, ctx.admin) == []
    assert [%{"writer" => nil}] = marks.("cms_core:user:after_update", joined, ctx.admin)
  end

  test "an event that hands over no record is from outside until its extension says whose it is",
       ctx do
    marks = &Events.touched(&1, %{site_id: ctx.site.id}, %{site_id: ctx.site.id, actor: &2})

    assert [%{"door" => "event", "writer" => nil}] = marks.("shop:order:paid", nil)
    assert Events.may_bring?("shop:order:paid", ctx.site.id)
    assert marks.("shop:order:paid", ctx.admin) == []
    assert marks.("runtime:compile:after_page", nil) == []
    refute Events.may_bring?("runtime:compile:after_page", ctx.site.id)
  end

  test "a run in memory keeps them too, and hands them to what its steps write", ctx do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.MemorySteps)
    {:ok, _on} = MishkaCmsCore.Settings.put(Memory.sites_key(), [ctx.site.id])

    workflow =
      flow!(
        ctx,
        [step("tells", "test.memory_tries", %{})],
        %{
          "triggers" => [%{"type" => "webhook", "settings" => %{}}],
          "limits" => %{"run_mode" => "memory"}
        }
      )

    {:ok, start} =
      ctx |> trigger(workflow) |> Map.fetch!(:id) |> Memory.Triggers.entry(ctx.site.id)

    input = %{"pid" => self(), "text" => "Hi"}

    assert {:answered, :ok, _answer} = Memory.Fire.fire(start, "e1", input, wait: true)
    assert_receive {:context, %{origin: %{touched: [%{"door" => "webhook"}]}}}
  end

  test "a card a person is asked with says whose words it asks about, and an ordinary one says nothing",
       ctx do
    workflow =
      flow!(ctx, [
        step("ask", "approval", %{
          "prompt" => "Send {{input.text}}?",
          "answered_by" => ["role:editor"]
        })
      ])

    for {words, marks} <- [{{:outside, "Nina"}, [@nina]}, {nil, nil}] do
      run = start!(ctx, workflow, %{"text" => "Hi"}, words)

      assert [wait] = waits(ctx, run)
      assert wait.decision["touched"] == marks
    end

    assert Said.asked([@nina]) =~ "Nina"
    assert Said.asked([]) == nil
  end

  test "a run started again from a step keeps the marks of its input and of the steps it took over",
       ctx do
    workflow =
      flow!(ctx, [
        text("a", "input.text"),
        step("work", "test.work", %{}, %{"retry" => %{"max_attempts" => 1}}),
        text("b", "steps.a.output.x")
      ])

    failed = start!(ctx, workflow, %{"text" => "Hi", "fail_once" => ["work"]})
    assert failed.state == :failed

    again =
      Ash.create!(Ash.Changeset.for_create(Run, :start_from, %{run_id: failed.id}, opts(ctx)))

    drain()
    run = MishkaAutomation.get_run!(again.id, opts(ctx))

    assert run.state == :succeeded
    assert run.data["touched"] == %{"input" => [@nina]}
    assert %{"a" => [@nina], "work" => [@nina], "b" => [@nina]} = touched(ctx, run)
  end

  property "in a real run a mark is lost only after a typed answer", ctx do
    check all(
            kinds <- list_of(member_of([:text, :length, :work]), min_length: 1, max_length: 4),
            max_runs: 8
          ) do
      steps =
        kinds
        |> Enum.with_index(1)
        |> Enum.map(fn {kind, n} -> link(kind, "s#{n}", answer_of(kinds, n - 1)) end)

      last = text("last", answer_of(kinds, length(kinds)))

      run = start!(ctx, flow!(ctx, steps ++ [last]), %{"text" => "Hi"})

      assert run.state == :succeeded
      assert touched(ctx, run)["last"] == if(held?(kinds), do: [@nina], else: [])
    end
  end

  defp answer_of(_kinds, 0), do: "input.text"

  defp answer_of(kinds, n) do
    case Enum.at(kinds, n - 1) do
      :work -> "steps.s#{n}.output.step"
      _kind -> "steps.s#{n}.output.x"
    end
  end

  defp link(:text, id, path), do: text(id, path)

  defp link(:length, id, path),
    do: step(id, "data.transform", %{"set" => %{"x" => %{"length" => path}}})

  # Its type names nothing it reads, so it may have read the input itself.
  defp link(:work, id, _path), do: step(id, "test.work", %{})

  defp held?(kinds) do
    kinds
    |> Enum.reduce(true, fn
      :text, held? -> held?
      :length, _held? -> false
      :work, _held? -> true
    end)
  end
end
