# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.AIAnswerWorkflowTest do
  @moduledoc """
  A shop answers a customer's question from its notes (#313), run by the real engine against the
  stand-in provider: Search Knowledge finds the notes, Answer from notes writes the answer, a person
  approves it with the answer in front of them, and a message carries it with its sources. A
  question the notes do not answer takes the `no_answer` pipe to a person. One run's Answer tab
  shows each number as a link to its note, to a site admin and a master. Two sites that ask the
  same question answer from their own notes, and a person's own note reaches no answer.
  """
  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.Knowledge, only: [index!: 1]

  require Ash.Query

  alias MishkaAutomation.{KnowledgeRead, Run, Usage}
  alias MishkaAutomation.Test.AI
  alias MishkaCmsCore.Notify.Notification

  @runs "/admin/dashboard/automation/runs/"
  @question "How long do I have to send a mug back?"

  setup ctx do
    person = person!(ctx.site)
    stand_in = AI.stand_in!()
    AI.provider!(stand_in, actor: person, tenant: ctx.site.id, fallback: false)

    refunds =
      note!(ctx,
        title: "Refund rules",
        text: "A mug may be sent back within 30 days of delivery.",
        actor: person
      )

    index!(ctx.site)

    %{person: person, stand_in: stand_in, refunds: refunds}
  end

  defp person!(site) do
    create_user_with_permissions!(
      [
        "admin:dashboard:automation:*"
        | MishkaAutomation.Test.KnowledgePageCase.admin_permissions()
      ],
      site_id: site.id
    )
  end

  defp step(id, type, settings),
    do: %{"id" => id, "group" => id, "type" => type, "name" => id, "settings" => settings}

  defp workflow!(site, person) do
    to = ["user:" <> person.id]

    steps = [
      step("find", "knowledge.search", %{"query" => "{{input.question}}"}),
      step("answer", "ai.answer", %{
        "question" => "{{input.question}}",
        "sources" => "{{steps.find.output.hits}}",
        "max_tokens" => 300
      }),
      step("check", "approval", %{"prompt" => "Send this answer?", "answered_by" => to}),
      step("tell", "cms.notify", %{
        "to" => to,
        "title" => "Answer to a customer",
        "text" => "{{steps.answer.output.text}}"
      }),
      step("hand", "cms.notify", %{
        "to" => to,
        "title" => "A question for you",
        "text" => "{{input.question}} {{steps.answer.output.why}}"
      })
    ]

    opts = [actor: person, tenant: site.id]

    %{
      project_id: create_project!(%{name: "Shop"}, opts).id,
      draft: %{
        "meta" => %{"name" => "Answer the shop's questions"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => Enum.map(steps, &%{"key" => &1["id"], "name" => &1["id"]}),
        "steps" => steps,
        "pipes" => [
          %{"from" => "find", "to" => "answer"},
          %{"from" => "find", "to" => "hand", "on" => "nothing"},
          %{"from" => "answer", "to" => "check", "on" => "answered"},
          %{"from" => "answer", "to" => "hand", "on" => "no_answer"},
          %{"from" => "check", "to" => "tell", "on" => "approved"}
        ]
      }
    }
    |> published_workflow!(opts)
    |> at_level!(4)
  end

  defp run!(site, person, question \\ @question) do
    workflow = workflow!(site, person)

    run =
      start_run!(%{workflow_id: workflow.id, input: %{"question" => question}},
        actor: person,
        tenant: site.id
      )

    drain()
    reload(run)
  end

  defp reload(run), do: Ash.get!(Run, run.id, tenant: run.site_id, authorize?: false)
  defp output(run, step), do: run.data["steps"][step]["output"]

  defp answered(sentences) do
    {:object,
     %{
       "answered" => true,
       "sentences" =>
         for({text, sources} <- sentences, do: %{"text" => text, "sources" => sources})
     }}
  end

  defp told(person) do
    Notification
    |> Ash.Query.filter(user_id == ^person.id and type == "automation:step:notify")
    |> Ash.read!(authorize?: false)
  end

  defp card!(run, person) do
    [actor: person, tenant: run.site_id]
    |> MishkaAutomation.list_waits!()
    |> Enum.find(&(&1.run_id == run.id and &1.state == :open))
  end

  test "a question is answered from the shop's notes, a person approves, and the message holds the answer with its source",
       ctx do
    AI.expect_call(ctx.stand_in, answered([{"You have 30 days from delivery.", [1]}]))
    run = run!(ctx.site, ctx.person)

    assert run.state == :waiting
    assert output(run, "answer")["answer"] == "You have 30 days from delivery [1]."
    assert told(ctx.person) == [], "nothing is sent before a person says yes"

    run
    |> card!(ctx.person)
    |> MishkaAutomation.answer_wait!(%{"answer" => "approved"},
      actor: ctx.person,
      tenant: ctx.site.id
    )

    drain()
    assert reload(run).state == :succeeded

    assert [%{body: sent}] = told(ctx.person)
    assert sent =~ "You have 30 days from delivery [1]."
    assert sent =~ "[1] Refund rules, version 1"

    assert [%{} = spent] =
             Usage
             |> Ash.Query.filter(run_id == ^run.id)
             |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    assert spent.job == "default"
  end

  test "One run's Answer tab opens each note from its number, for a site admin and a master",
       ctx do
    AI.expect_call(
      ctx.stand_in,
      answered([{"You have 30 days from delivery.", [1, 7]}, {"Postage is free.", [7]}])
    )

    run = run!(ctx.site, ctx.person)
    note = "/admin/dashboard/automation/knowledge/notes/" <> ctx.refunds.id

    site_admin = log_in(build_conn_for_host(), ctx.person)

    for conn <- [site_admin, ctx.master_conn] do
      {:ok, view, _html} = live(conn, @runs <> run.id <> "?tab=ai.answer&step=answer")
      html = render_async(view)

      assert has_element?(
               view,
               "[data-testid=run-answer-text]",
               "You have 30 days from delivery."
             )

      assert has_element?(view, ~s|a[data-testid=run-answer-number][href="#{note}"]|, "1")
      assert has_element?(view, "[data-testid=run-answer-source]", "Refund rules, version 1")
      assert has_element?(view, "[data-testid=run-answer-removed]")
      refute html =~ "Postage is free"

      assert {:ok, _page, opened} =
               view
               |> element("a[data-testid=run-answer-note]")
               |> render_click()
               |> follow_redirect(conn, note)

      assert opened =~ "Refund rules"
    end

    {:ok, other, _html} = live(site_admin, @runs <> run.id <> "?tab=ai.answer&step=find")
    render_async(other)
    assert has_element?(other, "[data-testid=run-answer-none]", "answers no question")
  end

  test "a question the notes do not answer goes to a person", ctx do
    AI.expect_call(ctx.stand_in, {:object, %{"answered" => false, "sentences" => []}})
    run = run!(ctx.site, ctx.person, "Can a mug be sent to the moon?")

    assert run.state == :succeeded
    assert run.data["steps"]["answer"]["outcome"] == "no_answer"
    refute Map.has_key?(run.data["steps"], "tell")

    assert [%{title: "A question for you", body: body}] = told(ctx.person)
    assert body =~ "to the moon?" and body =~ "do not answer"

    {:ok, view, _html} =
      live(ctx.master_conn, @runs <> run.id <> "?tab=ai.answer&step=answer")

    render_async(view)
    assert has_element?(view, "[data-testid=run-answer-none]", "do not answer the question")
  end

  test "with no note that fits, no model is asked and a person gets the question", ctx do
    run = run!(ctx.site, ctx.person, "zeppelin timetable")

    assert run.state == :succeeded
    refute Map.has_key?(run.data["steps"], "answer")
    assert [%{title: "A question for you"}] = told(ctx.person)
    refute_received {:ai_stand_in, _port, _seen}
  end

  test "two sites ask the same and answer from their own notes; a person's own note is in neither",
       ctx do
    other = create_site!()
    {:ok, _made} = MishkaAutomation.Knowledge.ensure_memories(other.id)
    {:ok, memory} = MishkaAutomation.Knowledge.site_memory(other.id)
    other_person = person!(other)
    other_stand_in = AI.stand_in!()
    AI.provider!(other_stand_in, actor: other_person, tenant: other.id, fallback: false)

    theirs =
      MishkaAutomation.Test.Knowledge.note!(memory,
        title: "Sending a mug back",
        text: "A mug may be sent back within 10 days.",
        actor: other_person
      )

    private =
      MishkaAutomation.Test.Knowledge.note!(nil,
        title: "My mug",
        text: "I sent a mug back after 99 days.",
        actor: ctx.site_admin
      )

    index!(ctx.site)

    asked =
      for {site, person, stand_in, note} <- [
            {ctx.site, ctx.person, ctx.stand_in, ctx.refunds},
            {other, other_person, other_stand_in, theirs}
          ] do
        AI.expect_call(stand_in, answered([{"The notes say how long.", [1, 2]}]))
        run = run!(site, person)

        assert [%{"n" => 1, "note_id" => cited}] = output(run, "answer")["cited"]
        assert cited == note.id

        read =
          KnowledgeRead
          |> Ash.Query.filter(run_id == ^run.id)
          |> Ash.read!(tenant: site.id, authorize?: false)
          |> Enum.map(& &1.note_id)

        assert read == [note.id]
        refute private.id in read

        [%{"content" => content}] = AI.assert_asked(stand_in).body["messages"]
        content
      end

    assert [ours, others] = asked
    assert ours =~ "30 days" and others =~ "10 days"
    refute ours =~ "10 days" or others =~ "30 days"
    refute ours =~ "99 days" or others =~ "99 days"
  end
end
