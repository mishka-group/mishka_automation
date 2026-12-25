# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Scenarios.ContentTest do
  @moduledoc """
  Whole workflows a site owner builds around the step Coding agent (#40), with a stand-in agent that
  calls the hub's tools and the blog's stand-in:

    * a digest of the week's posts, which an editor sends back once and then approves;
    * an import cleaned row by row, two at a time, each row a draft post;
    * pages translated in a workflow of their own, sent back until each keeps its link;
    * an error report one agent reads and another works on, only when the first is sure;
    * two agents side by side, and a step that has both answers.
  """
  # The blog's stand-in and the hub's counts are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Ready, only: [output: 2, site!: 1]
  import MishkaAutomation.Test.StandInAgent
  import MishkaAutomation.Test.UrlToDraft, only: [answer!: 3, card!: 2]

  require Ash.Query

  alias MishkaAutomation.{CodingMessage, CodingTask}
  alias MishkaAutomation.Engine.Data
  alias MishkaAutomation.Test.BlogDesk

  setup do
    BlogDesk.install!()
    site!(["admin:dashboard:blog:post"])
  end

  setup ctx, do: agent!(ctx, at_once: 2)

  defp step(group, id, type, settings),
    do: %{"id" => id, "group" => group, "type" => type, "name" => id, "settings" => settings}

  defp ask(group, id, settings), do: step(group, id, "agent.session", settings)
  defp log(group, id, message), do: step(group, id, "flow.log", %{"message" => message})

  defp workflow!(ctx, name, groups, steps, pipes) do
    draft = %{
      "meta" => %{"name" => name},
      "triggers" => [%{"type" => "manual"}],
      "groups" =>
        Enum.map(groups, fn
          key when is_binary(key) -> %{"key" => key, "name" => key}
          group -> group
        end),
      "steps" => steps,
      "pipes" => pipes
    }

    %{project_id: ctx.project.id, draft: draft} |> published_workflow!(opts(ctx)) |> at_level!(3)
  end

  defp run!(ctx, workflow, input \\ %{}) do
    run = start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx))
    drain()
    run
  end

  defp reload(ctx, run), do: MishkaAutomation.get_run!(run.id, opts(ctx))

  # The agent takes the oldest task, hands in what `answer` makes of it, and the runs go on.
  defp works!(ctx, answer) do
    task = take!(ctx.agent)
    said = hand_in!(ctx.agent, task.task_id, answer.(task))
    drain()
    {task, said}
  end

  defp ready(ctx), do: call!(ctx.agent, "tasks.list").ready
  defp tasks(ctx), do: Ash.read!(CodingTask, tenant: ctx.site.id, authorize?: false)

  test "a digest of the week's posts is written, sent back by its editor and mailed", ctx do
    for title <- ["Blue mugs", "Winter hours"],
        do: BlogDesk.post!(ctx.site.id, %{title: title, excerpt: "About #{title}."})

    fields = for name <- ~w(subject body), do: %{"name" => name}

    steps = [
      step("read", "posts", "cms.tool_call", %{
        "tool" => "blog:blog_post:published",
        "args" => %{}
      }),
      ask("write", "digest", %{
        "task" => "Write the digest of the week from posts.",
        "input" => [%{"name" => "posts", "value" => "{{steps.posts.output.records}}"}],
        "fields" => fields
      }),
      step("ask", "approve", "approval", %{
        "title" => "{{steps.digest.output.output.subject}}",
        "prompt" => "Send it?",
        "look_text" => "{{steps.digest.output.output.body}}",
        "answered_by" => ["user:" <> ctx.admin.id]
      }),
      step("send", "mail", "cms.send_email", %{
        "to" => "list@example.org",
        "subject" => "{{steps.digest.output.output.subject}}",
        "body" => "{{steps.digest.output.output.body}}"
      }),
      log("nobody", "say", "No digest this week: {{steps.digest.output.why}}")
    ]

    pipes = [
      %{"from" => "read", "to" => "write"},
      %{"from" => "write", "to" => "ask"},
      %{"from" => "write", "to" => "nobody", "on" => "late"},
      %{"from" => "ask", "to" => "send", "on" => "approved"}
    ]

    workflow = workflow!(ctx, "Digest", ~w(read write ask send nobody), steps, pipes)
    run = run!(ctx, workflow)

    {task, _done} =
      works!(ctx, fn _task ->
        %{"output" => %{"subject" => "Two news", "body" => "A very long text."}}
      end)

    assert ["Blue mugs", "Winter hours"] = task.input.posts |> Enum.map(& &1.title) |> Enum.sort()
    assert %{title: "Two news", decision: decision} = card!(ctx, run)
    assert decision["look"]["text"] == "A very long text."

    run = answer!(ctx, run, %{"answer" => "changes", "back_to" => "digest", "note" => "Shorter."})
    assert run.state == :waiting

    {again, _done} =
      works!(ctx, fn _task -> %{"output" => %{"subject" => "Two news", "body" => "Short."}} end)

    assert again.task_id == task.task_id

    assert [%{text: note}] =
             CodingMessage
             |> Ash.Query.filter(task_id == ^task.task_id)
             |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    assert unmarked(note) =~ "Shorter."

    run = answer!(ctx, run, %{"answer" => "approved"})
    assert run.state == :succeeded
    assert %{"to" => "list@example.org", "subject" => "Two news"} = output(run, "mail")
  end

  test "an import is cleaned two rows at a time, each row a draft post", ctx do
    each = %{
      "key" => "each",
      "name" => "Each row",
      "mode" => "for_each",
      "rules" => %{"items" => "input.rows", "max_parallel" => 2}
    }

    steps = [
      ask("each", "clean", %{
        "task" => "Clean this row of a shop's old list: {{item.raw}}",
        "fields" => [
          %{"name" => "title"},
          %{"name" => "slug"},
          %{"name" => "price", "kind" => "number"}
        ]
      }),
      step("each", "save", "cms.tool_call", %{
        "tool" => "blog:blog_post:create",
        "args" => %{
          "title" => "{{steps.clean.output.output.title}}",
          "slug" => "{{steps.clean.output.output.slug}}",
          "content" => "It costs {{steps.clean.output.output.price}}.",
          "status" => "draft"
        }
      })
    ]

    rows = for name <- ~w(mug cup bowl), do: %{"raw" => "  #{name};; 4,50 "}
    run = run!(ctx, workflow!(ctx, "Import", [each], steps, []), %{"rows" => rows})
    assert length(ready(ctx)) == 2

    clean = fn task ->
      [name] = Regex.run(~r/mug|cup|bowl/, task.body)
      %{"output" => %{"title" => String.capitalize(name), "slug" => name, "price" => 4.5}}
    end

    # The first answer has its price as a word, so it goes back.
    %{task_id: id} = task = take!(ctx.agent)
    wrong = put_in(clean.(task), ["output", "price"], "cheap")
    wrong = Map.merge(%{"task_id" => id, "summary" => "Done"}, wrong)
    assert refused(ctx.agent, "tasks.submit", wrong) =~ "price: "
    assert %{result: "done"} = hand_in!(ctx.agent, id, clean.(task))
    drain()

    for _row <- 1..2, do: assert({_task, %{result: "done"}} = works!(ctx, clean))

    assert reload(ctx, run).state == :succeeded
    posts = ctx.site.id |> BlogDesk.posts() |> Enum.sort_by(& &1.slug)
    assert ~w(bowl cup mug) = Enum.map(posts, & &1.slug)
    assert Enum.all?(posts, &(&1.status == :draft and &1.content == "It costs 4.5."))
  end

  test "each page is translated by a workflow of its own, until it keeps its link", ctx do
    keeps = %{
      "script" => "string.find(steps.words.output.output.text, input.link, 1, true) ~= nil",
      "language" => "lua"
    }

    steps = [
      ask("write", "words", %{
        "task" => "Translate the page to German and keep its link: {{input.text}}",
        "fields" => [%{"name" => "title"}, %{"name" => "text"}]
      }),
      step("check", "link", "condition", keeps),
      step("save", "draft", "cms.tool_call", %{
        "tool" => "blog:blog_post:create",
        "args" => %{
          "title" => "{{steps.words.output.output.title}}",
          "slug" => "de-{{input.slug}}",
          "content" => "{{steps.words.output.output.text}}",
          "language" => "de",
          "status" => "draft"
        }
      })
    ]

    pipes = [
      %{"from" => "write", "to" => "check"},
      %{"from" => "check", "to" => "save", "on" => "true"},
      %{
        "from" => "check",
        "to" => "write",
        "on" => "false",
        "kind" => "loop",
        "max_visits" => 3
      }
    ]

    one = workflow!(ctx, "Translate a page", ~w(write check save), steps, pipes)

    each = %{
      "key" => "each",
      "name" => "Each page",
      "mode" => "for_each",
      "rules" => %{"items" => "input.pages", "max_parallel" => 1}
    }

    call =
      step("each", "page", "flow.subflow", %{
        "workflow_id" => one.id,
        "input" => %{
          "text" => "{{item.text}}",
          "link" => "{{item.link}}",
          "slug" => "{{item.slug}}"
        }
      })

    pages =
      for slug <- ~w(start install),
          do: %{"text" => "See /#{slug}", "link" => "/#{slug}", "slug" => slug}

    run = run!(ctx, workflow!(ctx, "Translate", [each], [call], []), %{"pages" => pages})

    page = &%{"output" => %{"title" => "Seite", "text" => &1}}
    {first, _done} = works!(ctx, fn _task -> page.("Siehe oben") end)
    {again, _done} = works!(ctx, fn _task -> page.("Siehe /start") end)
    assert again.task_id == first.task_id
    works!(ctx, fn _task -> page.("Siehe /install") end)

    assert reload(ctx, run).state == :succeeded
    posts = ctx.site.id |> BlogDesk.posts() |> Enum.sort_by(& &1.slug)

    assert [{"de-install", "Siehe /install"}, {"de-start", "Siehe /start"}] =
             Enum.map(posts, &{&1.slug, &1.content})

    assert Enum.all?(posts, &(&1.language == "de"))
  end

  describe "an error report" do
    defp report!(ctx) do
      steps = [
        ask("read", "cause", %{
          "task" => "Find the cause of this error: {{input.trace}}",
          "fields" => [
            %{"name" => "file"},
            %{"name" => "cause"},
            %{"name" => "sure", "kind" => "yes_no"}
          ]
        }),
        step("sure", "known", "condition", %{
          "rules" => [
            %{"path" => "steps.cause.output.output.sure", "op" => "eq", "value" => true}
          ]
        }),
        ask("fix", "patch", %{
          "task" => "Write the fix of {{steps.cause.output.output.file}} as a patch.",
          "input" => [%{"name" => "found", "value" => "{{steps.cause.output.output}}"}]
        }),
        log("person", "tell", "Look at it: {{steps.cause.output.output.cause}}")
      ]

      pipes = [
        %{"from" => "read", "to" => "sure"},
        %{"from" => "sure", "to" => "fix", "on" => "true"},
        %{"from" => "sure", "to" => "person", "on" => "false"}
      ]

      workflow = workflow!(ctx, "Error to fix", ~w(read sure fix person), steps, pipes)
      run!(ctx, workflow, %{"trace" => "** (KeyError) key :id, lib/cart.ex:12"})
    end

    defp found(sure),
      do: fn _task ->
        %{"output" => %{"file" => "lib/cart.ex", "cause" => "An empty cart", "sure" => sure}}
      end

    test "a sure agent's answer is the next agent's task, and its patch goes on as a file", ctx do
      run = report!(ctx)
      {first, _done} = works!(ctx, found(true))
      assert first.body =~ "KeyError"

      {second, _done} =
        works!(ctx, fn _task ->
          %{
            "answer" => "Checks for it.",
            "files" => [%{"name" => "fix.patch", "text" => "--- a"}]
          }
        end)

      assert second.title == "Write the fix of lib/cart.ex as a patch."
      assert %{file: "lib/cart.ex", cause: "An empty cart", sure: true} = second.input.found

      run = reload(ctx, run)
      assert run.state == :succeeded
      assert %{"files" => [%{"name" => "fix.patch", "text" => "--- a"}]} = output(run, "patch")
    end

    test "one that is not sure is told to a person, and no second agent is asked", ctx do
      run = report!(ctx)
      works!(ctx, found(false))
      run = reload(ctx, run)
      assert run.state == :succeeded
      assert unmarked(output(run, "tell")["message"]) =~ "An empty cart"
      assert length(tasks(ctx)) == 1
    end
  end

  test "two agents work side by side, and the next step has both answers", ctx do
    both = %{"key" => "both", "name" => "Both", "mode" => "together", "rules" => %{}}

    steps =
      for name <- ~w(short long), do: ask("both", name, %{"task" => "Write a #{name} title"})

    workflow = workflow!(ctx, "Two tries", [both], steps, [])
    run = run!(ctx, workflow)

    tries =
      for %{task_id: id} <- ready(ctx), do: call!(ctx.agent, "tasks.claim", %{"task_id" => id})

    assert [_one, _two] = tries

    for %{task_id: id, title: title} <- Enum.reverse(tries) do
      hand_in!(ctx.agent, id, %{"answer" => "For " <> title})
      drain()
    end

    run = reload(ctx, run)
    assert run.state == :succeeded
    %{"output" => output} = run.data["steps"]["both__join"]

    assert ["For Write a short title", "For Write a long title"] =
             output[Data.branches()]
             |> Data.merged(opts(ctx))
             |> Enum.map(& &1["output"]["answer"])
  end
end
