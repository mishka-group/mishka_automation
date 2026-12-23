# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.AssistantWorkflowTest do
  @moduledoc """
  From a wish to a run (#323): a person asks the assistant for a workflow, it changes the draft as
  them, they publish it by hand and it runs, as a site admin and as a master on that site. And why a
  branch of a Classify step follows the label's own pipe: the same draft with a condition on the label
  runs past nobody.
  """
  use MishkaAutomation.Test.Case, async: false

  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.AI.Assistant
  alias MishkaAutomation.{AssistantMessage, Run, Workflow}
  alias MishkaAutomation.Builder.Door
  alias MishkaAutomation.Test.{AI, AssistantPage, WorkflowAgent}
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsCore.Install.Extensions

  # A public address written as an IP, so the check needs no DNS; Req.Test answers for it.
  @page "http://93.184.215.14/"

  setup :set_req_test_to_shared
  setup :automation_site

  setup ctx do
    stand_in = AI.stand_in!()
    AI.provider!(stand_in, opts(ctx))
    AssistantPage.install!()
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")

    workflow =
      create_workflow!(
        %{
          name: "My workflow",
          project_id: ctx.project.id,
          draft: %{
            "triggers" => [%{"type" => "manual"}],
            "groups" => [%{"key" => "main", "name" => "Main"}],
            "steps" => []
          }
        },
        opts(ctx)
      )

    %{stand_in: stand_in, workflow: workflow}
  end

  defp add(group, type, id, name, settings),
    do: %{
      "op" => "add_step",
      "group" => group,
      "type" => type,
      "id" => id,
      "name" => name,
      "settings" => settings
    }

  # `person` asks on their page, and the model sends `ops` and its last words.
  defp asked!(ctx, person, text, ops) do
    input = %{"id" => ctx.workflow.id, "label" => "As asked", "ops" => ops}
    AI.expect_call(ctx.stand_in, {:tool_call, "workflows-apply", %{"input" => input}})
    AI.expect_call(ctx.stand_in, {:text, "It is in the draft."})

    page = AssistantPage.open!(ctx.workflow, person)
    assert {:ok, %{run_id: run_id}} = Assistant.ask(page, text, person)
    drain()
    :ok = DocumentSession.close(page.token)
    assert %{state: :done} = answer = AssistantMessage.of_run(run_id, ctx.site.id)
    answer
  end

  # The same `ops` by the same tool, sent by an agent outside, so on any builder.
  defp drafted!(ctx, ops) do
    input = %{"id" => ctx.workflow.id, "label" => "As asked", "ops" => ops}
    :ok = WorkflowAgent.open!(ctx.workflow, ctx.admin)
    assert {:ok, _landed} = WorkflowAgent.call(ctx.admin, ctx.site.id, "workflows.apply", input)
  end

  defp published!(ctx, person) do
    Workflow
    |> Ash.get!(ctx.workflow.id, action: :read_any, actor: person)
    |> Ash.Changeset.for_update(
      MishkaAutomation.Scope.action(person, :publish),
      %{},
      [actor: person] ++ if(person.site_id, do: [tenant: ctx.site.id], else: [])
    )
    |> Ash.update!()
  end

  defp ran!(ctx, attrs) do
    run = start_run!(Map.put(attrs, :workflow_id, ctx.workflow.id), opts(ctx))
    drain()
    Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false)
  end

  for who <- [:site_admin, :master] do
    # Needs the assistant's part of the builder (mishka_cms_builder 0.0.6, TODO.md).
    @tag who: who,
         skip: if(!Door.there?(), do: "the installed builder has no part for an assistant")
    test "a #{who} asks, publishes and tries what was drafted", ctx do
      person =
        if ctx.who == :master,
          do: create_user_with_permissions!(["admin:dashboard:*"]),
          else: ctx.admin

      answer =
        asked!(ctx, person, "Every Monday fetch the feed, and ask me about a summary of it.", [
          %{
            "op" => "set_trigger",
            "type" => "schedule",
            "settings" => %{"cron" => "0 9 * * 1", "timezone" => "Etc/UTC"}
          },
          add("main", "http", "feed", "Fetch the feed", %{"url" => "https://example.com/feed"}),
          add("main", "ai.generate", "summary", "Write the summary", %{
            "prompt" => "Summarise: {{steps.feed.output.body}}"
          }),
          add("main", "approval", "ask", "Ask me", %{
            "prompt" => "Is this right?",
            "look_text" => "{{steps.summary.output.text}}",
            "answered_by" => ["user:" <> person.id]
          }),
          add("main", "flow.log", "note", "Note it", %{"message" => "Approved."})
        ])

      assert length(answer.changed) == 5
      assert answer.person_id == person.id
      refute Enum.any?(answer.to_do, &(&1["level"] == "error"))

      # The assistant published nothing: a person does.
      assert %{state: :draft} =
               Ash.get!(Workflow, ctx.workflow.id, action: :read_any, actor: person)

      assert %{state: :active, live_version_id: <<_id::binary>>} = published!(ctx, person)

      run = ran!(ctx, %{sandbox: true, input: %{}})
      assert run.state == :succeeded, inspect(run.error)
      assert Map.keys(run.data["steps"]) == ~w(ask feed note summary)
    end
  end

  # A message sorted by Classify, then the group that notes a complaint, down `pipe`.
  defp sorted!(ctx, pipe) do
    drafted!(ctx, [
      add("main", "ai.classify", "sort", "Sort it", %{
        "prompt" => "{{input.message}}",
        "labels" => [
          %{"key" => "order", "means" => "They write about an order."},
          %{"key" => "complaint", "means" => "They complain."}
        ]
      }),
      %{"op" => "add_group", "name" => "On a complaint", "id" => "tell"},
      add("tell", "flow.log", "told", "Note it", %{"message" => "A complaint came in."}),
      Map.merge(%{"op" => "add_pipe", "from" => "main", "to" => "tell"}, pipe)
    ])

    ctx |> published!(ctx.admin) |> at_level!(4)

    AI.expect_call(
      ctx.stand_in,
      {:object, %{"label" => "complaint", "why" => "They are cross.", "confidence" => 90}}
    )

    ran!(ctx, %{input: %{"message" => "This is broken."}})
  end

  test "the pipe of its label leads a complaint on", ctx do
    run = sorted!(ctx, %{"kind" => "success", "setup" => %{"on" => "complaint"}})
    assert run.state == :succeeded, inspect(run.error)
    assert run.data["steps"]["sort"]["outcome"] == "complaint"
    assert Map.has_key?(run.data["steps"], "told")
  end

  test "a condition on the label leads it nowhere, which the run says too", ctx do
    run =
      sorted!(ctx, %{
        "kind" => "condition",
        "setup" => %{
          "value" => "steps.sort.output.label",
          "is" => "eq",
          "compared_with" => "complaint"
        }
      })

    assert run.data["steps"]["sort"]["outcome"] == "complaint"
    refute Map.has_key?(run.data["steps"], "told")
    assert run.data["ended_on"] == "complaint"
  end

  # A model asks with a step whether its rules hold, then leads on by a pipe that reads the answer.
  test "a group whose last step asks a rule leads on by a condition that reads what it answered",
       ctx do
    drafted!(ctx, [
      add("main", "condition", "size", "Bigger than 5 MB", %{
        "rules" => [%{"path" => "input.size", "op" => "gt", "value" => 5_242_880}]
      }),
      %{"op" => "add_group", "id" => "big", "name" => "A big file"},
      add("big", "flow.log", "told", "Note it", %{"message" => "{{input.name}}"}),
      %{
        "op" => "add_pipe",
        "from" => "main",
        "to" => "big",
        "kind" => "condition",
        "setup" => %{
          "value" => "steps.size.output.holds",
          "is" => "eq",
          "compared_with" => "true"
        }
      }
    ])

    ctx |> published!(ctx.admin) |> at_level!(4)
    big = ran!(ctx, %{input: %{"size" => 6_000_000, "name" => "film"}})
    assert Map.has_key?(big.data["steps"], "told")
    small = ran!(ctx, %{input: %{"size" => 10, "name" => "icon"}})
    refute Map.has_key?(small.data["steps"], "told")
  end

  # What step_types and read_graph say of a loop and of the values made from its list
  # (`GroupMode.ForEach.hands_on/0`, the `set` of data.transform), as a model writes it.
  test "a loop hands on what failed, with its output, to the group after it", ctx do
    stub_net(fn conn ->
      case conn.request_path do
        "/" ->
          conn
          |> Plug.Conn.put_resp_content_type("text/html")
          |> Plug.Conn.send_resp(200, ~s(<a href="/well">1</a> <a href="/gone">2</a>))

        "/gone" ->
          Plug.Conn.send_resp(conn, 404, "")

        _well ->
          Plug.Conn.send_resp(conn, 200, "ok")
      end
    end)

    drafted!(ctx, [
      add("main", "http", "page", "Read the page", %{"url" => @page}),
      add("main", "data.transform", "links", "Its links", %{
        "set" => %{"list" => %{"links" => "steps.page.output.body", "of" => @page}}
      }),
      %{
        "op" => "add_group",
        "id" => "each",
        "name" => "Each link",
        "setup" => %{
          "mode" => "for_each",
          "items" => "steps.links.output.list",
          "on_failure" => "continue"
        }
      },
      add("each", "health_check", "check", "Check it", %{"url_from" => "item"}),
      %{"op" => "add_group", "id" => "after", "name" => "All of them"},
      add("after", "data.transform", "bad", "The failed ones", %{
        "set" => %{
          "list" => %{
            "filter" => "steps.each__join.output",
            "where" => %{"output.healthy" => false}
          }
        }
      }),
      add("after", "data.transform", "lines", "One a line", %{
        "set" => %{
          "text" => %{
            "join" => "steps.bad.output.list",
            "as" => "{{output.url}} {{output.status}}",
            "with" => ", "
          }
        }
      }),
      %{"op" => "add_pipe", "from" => "main", "to" => "each"},
      %{"op" => "add_pipe", "from" => "each", "to" => "after"}
    ])

    ctx |> published!(ctx.admin) |> at_level!(4)
    run = ran!(ctx, %{input: %{}})
    assert run.state == :succeeded, inspect(run.error)
    assert run.data["steps"]["lines"]["output"] == %{"text" => @page <> "gone 404"}
  end
end
