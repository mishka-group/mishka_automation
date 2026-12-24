# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.AssistantFilterTest do
  @moduledoc """
  "Every Monday make a list of the posts without a description" (#326): a post with none has nil and
  not an empty text, and a filter that matched nothing ended every run well and told nobody. The
  filter now takes both, and whoever writes one hears at once how many of the site's records it keeps:
  the model, and the person who asked, a site admin or a master.
  """
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.AI.Assistant
  alias MishkaAutomation.{AssistantMessage, Run, Scope, StepRun, Workflow}
  alias MishkaAutomation.Builder.Finds
  alias MishkaAutomation.Test.{AI, AssistantPage, BlogDesk, WorkflowAgent}
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsCore.Install.Extensions

  setup :automation_site

  setup ctx do
    BlogDesk.install!()
    stand_in = AI.stand_in!()
    AI.provider!(stand_in, opts(ctx))
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_blog, "0.0.0")

    editor =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:blog:post"],
        site_id: ctx.site.id
      )

    BlogDesk.post!(ctx.site.id, %{title: "Nobody wrote one", excerpt: nil})
    BlogDesk.post!(ctx.site.id, %{title: "It was taken out", excerpt: ""})
    BlogDesk.post!(ctx.site.id, %{title: "It has one", excerpt: "A first look"})
    other = Ecto.UUID.generate()
    BlogDesk.post!(other, %{title: "Another site's", excerpt: nil})

    workflow =
      create_workflow!(
        %{
          name: "Posts without a description",
          project_id: ctx.project.id,
          draft: %{
            "triggers" => [%{"type" => "manual"}],
            "groups" => [%{"key" => "main", "name" => "Main"}],
            "steps" => []
          }
        },
        opts(ctx)
      )

    %{stand_in: stand_in, workflow: workflow, editor: editor}
  end

  defp person(%{who: :master}), do: create_user_with_permissions!(["admin:dashboard:*"])
  defp person(ctx), do: ctx.editor

  defp read,
    do: step("posts", "cms.tool_call", "Read the posts", %{"tool" => "blog:blog_post:read"})

  defp pick(where, path \\ "steps.posts.output.records"),
    do:
      step("pick", "data.transform", "Find the ones without", %{
        "set" => %{"missing" => %{"filter" => path, "where" => where}}
      })

  defp step(id, type, name, settings),
    do: %{"id" => id, "group" => "main", "type" => type, "name" => name, "settings" => settings}

  defp add(step), do: Map.put(step, "op", "add_step")

  # `person` asks on their page; the model sends each of `calls`, then its last words.
  defp asked!(ctx, person, calls) do
    for ops <- calls do
      input = %{"id" => ctx.workflow.id, "label" => "As asked", "ops" => ops}
      AI.expect_call(ctx.stand_in, {:tool_call, "workflows-apply", %{"input" => input}})
    end

    AI.expect_call(ctx.stand_in, {:text, "It is in the draft."})
    page = AssistantPage.open!(ctx.workflow, person)

    assert {:ok, %{run_id: run_id}} =
             Assistant.ask(page, "Make a list of the posts without a description.", person)

    drain()
    :ok = DocumentSession.close(page.token)
    AssistantMessage.of_run(run_id, ctx.site.id)
  end

  defp found(steps, ctx, person, changed \\ ["pick"]),
    do: Finds.of(steps, changed, %{actor: person, site_id: ctx.site.id})

  for who <- [:site_admin, :master] do
    @tag who: who
    test "a #{who} reads how many posts the filter keeps, and the run lists them", ctx do
      answer = asked!(ctx, person(ctx), [[add(read()), add(pick(%{"excerpt" => ""}))]])

      assert unmarked(List.last(answer.changed)) ==
               ~s("Find the ones without" keeps 2 of the 3 records it reads now.)

      # The model hears it too, and no post is in what it hears.
      _asked = AI.assert_asked(ctx.stand_in)
      told = JSON.encode!(AI.assert_asked(ctx.stand_in).body)
      assert told =~ "finds"
      refute told =~ "Nobody wrote one"
      refute told =~ "A first look"

      stored = Ash.get!(Workflow, ctx.workflow.id, action: :read_any, actor: ctx.editor)
      assert {:ok, %{state: :active}} = Scope.update(stored, :publish, %{}, ctx.editor)

      run =
        start_run!(%{workflow_id: ctx.workflow.id}, actor: ctx.editor, tenant: ctx.site.id)

      drain()
      run = Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false)

      titles =
        StepRun
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)
        |> Enum.find(&(&1.run_id == run.id and &1.step_id == "pick"))
        |> then(& &1.output["missing"])
        |> Enum.map(& &1["title"])

      assert Enum.sort(titles) == ["It was taken out", "Nobody wrote one"]
    end
  end

  test "a filter that keeps nothing says so with how often its field is empty, and only the last count is told",
       ctx do
    wrong = pick(%{"excerpt" => "none"})

    mended = %{
      "op" => "set_up_step",
      "step" => "pick",
      "settings" => pick(%{"excerpt" => ""})["settings"]
    }

    answer = asked!(ctx, ctx.editor, [[add(read()), add(wrong)], [mended]])

    counts =
      for line <- answer.changed, line = unmarked(line), line =~ "records it reads now", do: line

    assert counts == [~s("Find the ones without" keeps 2 of the 3 records it reads now.)]

    _asked = AI.assert_asked(ctx.stand_in)
    told = JSON.encode!(AI.assert_asked(ctx.stand_in).body)
    assert unmarked(told) =~ "keeps none of the 3 records it reads now."

    assert [%{keeps: 0, of: 3, fields: %{"excerpt" => %{empty: 2, filled: 1}}}] =
             found([read(), wrong], ctx, ctx.editor)
  end

  test "the other ways to write a field that is empty, filled or compared", ctx do
    for {where, keeps} <- [
          {%{"excerpt" => nil}, 2},
          {%{"excerpt" => %{"op" => "empty"}}, 2},
          {%{"excerpt" => %{"op" => "not_empty"}}, 1},
          {%{"excerpt" => %{"op" => "contains", "value" => "first"}}, 1},
          {%{"title" => "It has one"}, 1},
          {%{"nowhere" => ""}, 3}
        ] do
      assert [%{keeps: ^keeps, of: 3}] = found([read(), pick(where)], ctx, ctx.editor)
    end
  end

  test "a filter of a filter is followed back to the read, also when only the read was changed",
       ctx do
    first = pick(%{"excerpt" => ""})

    second =
      step("again", "data.transform", "Of those", %{
        "set" => %{
          "one" => %{
            "filter" => "steps.pick.output.missing",
            "where" => %{"title" => "It was taken out"}
          }
        }
      })

    assert [%{step: "pick", keeps: 2}, %{step: "again", keeps: 1, of: 2}] =
             found([read(), first, second], ctx, ctx.editor, ["posts"])
  end

  test "nothing is guessed, and no tool is called that the person or the site may not use", ctx do
    steps = [read(), pick(%{"excerpt" => ""})]
    assert found(steps, ctx, ctx.editor, ["another"]) == []
    assert found([pick(%{"excerpt" => ""}, "input.items")], ctx, ctx.editor) == []
    assert Finds.of(steps, ["pick"], %{actor: ctx.editor, site_id: nil}) == []

    from_run = put_in(read(), ["settings", "args"], %{"id" => "{{input.id}}"})
    assert found([from_run, pick(%{"excerpt" => ""})], ctx, ctx.editor) == []

    circle = pick(%{"excerpt" => ""}, "steps.pick.output.missing")
    assert found([circle], ctx, ctx.editor) == []

    # Someone who may not read the blog hears nothing of it.
    nobody =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

    refute Enum.any?(found(steps, ctx, nobody), &(&1.of > 0))
  end

  test "an agent outside hears it in the tool's answer", ctx do
    :ok = WorkflowAgent.open!(ctx.workflow, ctx.editor)

    assert {:ok, answer} =
             WorkflowAgent.call(ctx.editor, ctx.site.id, "workflows.apply", %{
               "id" => ctx.workflow.id,
               "label" => "A list",
               "ops" => [add(read()), add(pick(%{"excerpt" => ""}))]
             })

    assert unmarked(inspect(answer)) =~ "keeps 2 of the 3 records it reads now."
  end

  test "an operator nobody knows is refused where the step is set up", ctx do
    :ok = WorkflowAgent.open!(ctx.workflow, ctx.editor)

    assert {:failed, why} =
             WorkflowAgent.call(ctx.editor, ctx.site.id, "workflows.apply", %{
               "id" => ctx.workflow.id,
               "label" => "A list",
               "ops" => [add(read()), add(pick(%{"excerpt" => %{"op" => "is_nil"}}))]
             })

    assert unmarked(why) =~ "filter knows no is_nil. It takes one of: eq, neq"
  end
end
