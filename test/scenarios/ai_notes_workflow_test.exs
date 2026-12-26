# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.AINotesWorkflowTest do
  @moduledoc """
  A shop's AI steps read its notes and its reviewer's lessons before they ask and keep their answers
  after (#314), run by the real engine against the stand-in provider, through the two hooks of the
  step pipeline, "Add notes and lessons" and "Write memory":

    * a reply is written with the workflow's approved lesson and the shop's note in its request, both
      as data after the prompt, and the run lists what it read; a note that waits for a person,
      another workflow's lesson, another site's note and a person's own note are in no request;
    * a search refused stops the step before its model is asked, and its retry rule applies;
    * the answer is kept as a note of the run a later step of the same run finds, and no other
      workflow does; one kept for the workflow is found by its next run;
    * a draft rejected with "Keep this as a lesson" is in the next run's request once a person
      approved the lesson (#315), and not before;
    * an agent reads once, and each of its turns sends the same words;
    * a site that switches a hook off gets no notes, or keeps none, from the next step on.
  """
  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.Knowledge, only: [decide_share: 3, index!: 1, share_request: 1]
  import MishkaAutomation.Test.Spend, only: [budget!: 2]

  require Ash.Query

  alias MishkaAutomation.Hooks.{AddNotesAndLessons, WriteMemory}
  alias MishkaAutomation.{Knowledge, KnowledgeMemory, KnowledgeNote, KnowledgeRead, Run}
  alias MishkaAutomation.Knowledge.Search
  alias MishkaAutomation.{RunEvent, StepRun}
  alias MishkaAutomation.Settings.Pipeline
  alias MishkaAutomation.Test.AI

  @runs "/admin/dashboard/automation/runs/"
  @prompt "Write a short reply to: {{input.question}}"
  @question "How long do I have to send a mug back?"

  defmodule Refuses do
    @moduledoc "A plugin of the search that refuses every one."
    def call(data), do: {:reply, :halt, %{data | refuse: "No search before nine."}}
  end

  setup ctx do
    person = person!(ctx.site)
    stand_in = AI.stand_in!()

    AI.provider!(stand_in,
      actor: person,
      tenant: ctx.site.id,
      fallback: false,
      models: ["stand-in"],
      prices: %{"stand-in" => {10, 10}}
    )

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

  defp step(id, type, settings, more \\ %{}),
    do:
      Map.merge(
        %{"id" => id, "group" => "g", "type" => type, "name" => id, "settings" => settings},
        more
      )

  defp reply(settings \\ %{}, more \\ %{}),
    do: step("reply", "ai.generate", Map.merge(%{"prompt" => @prompt}, settings), more)

  defp workflow!(site, person, steps, more \\ %{}) do
    opts = [actor: person, tenant: site.id]

    %{
      project_id: more[:project_id] || create_project!(opts).id,
      draft: %{
        "meta" => %{"name" => "Answer the shop's questions"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "g", "name" => "g"}],
        "steps" => steps
      }
    }
    |> published_workflow!(opts)
    |> at_level!(4)
  end

  defp run!(workflow, person, input \\ %{"question" => @question}) do
    run =
      start_run!(%{workflow_id: workflow.id, input: input},
        actor: person,
        tenant: workflow.site_id
      )

    drain()
    reload(run)
  end

  defp reload(run), do: Ash.get!(Run, run.id, tenant: run.site_id, authorize?: false)

  defp lesson!(ctx, workflow, text, attrs \\ []) do
    note!(
      ctx,
      Keyword.merge(
        [
          title: "Reviewer said: " <> text,
          text: text,
          kind: :lesson,
          scope: :workflow,
          workflow_id: workflow.id,
          project_id: workflow.project_id,
          actor: ctx.person
        ],
        attrs
      )
    )
  end

  # The project's memory lets a workflow's notes in without a person.
  defp open_memory!(workflow, person) do
    KnowledgeMemory
    |> Ash.Query.filter(origin == :project and project_id == ^workflow.project_id)
    |> Ash.read_one!(tenant: workflow.site_id, authorize?: false)
    |> Ash.Changeset.for_update(:update, %{bot_notes_wait: false},
      actor: person,
      tenant: workflow.site_id
    )
    |> Ash.update!()
  end

  defp reads(run) do
    KnowledgeRead
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.Query.sort(id: :asc)
    |> Ash.read!(tenant: run.site_id, authorize?: false)
  end

  defp said(run) do
    RunEvent
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.read!(tenant: run.site_id, authorize?: false)
    |> Enum.map(& &1.message)
  end

  defp asked(stand_in), do: AI.assert_asked(stand_in).body["messages"] |> Enum.map(&text/1)

  defp text(%{"content" => content}) when is_binary(content), do: content

  defp text(%{"content" => content}),
    do: Enum.map_join(content, "\n", &(&1["text"] || &1["type"]))

  defp kept(site) do
    KnowledgeNote
    |> Ash.Query.filter(added_through == :workflow)
    |> Ash.read!(tenant: site.id, authorize?: false)
  end

  defp switch!(ctx, place, module, on?),
    do:
      {:ok, _saved} = Pipeline.save(ctx.person, ctx.site.id, %{place => [switched(module, on?)]})

  defp switched(module, on?), do: %{key: Pipeline.hook_key(module), on?: on?}

  describe "a step that reads notes before it asks" do
    test "is sent the approved lesson, then the note, as data after its prompt, and the run lists them",
         ctx do
      workflow = workflow!(ctx.site, ctx.person, [reply(%{"notes" => %{"on" => true}})])
      lesson = lesson!(ctx, workflow, "Greet the customer by name.")
      index!(ctx.site)

      AI.expect_call(ctx.stand_in, {:text, "Dear Ada, you have 30 days."})
      run = run!(workflow, ctx.person)
      assert run.state == :succeeded, inspect(said(run))

      assert [content] = asked(ctx.stand_in)
      assert content =~ ~r/\AWrite a short reply to: How long do I have/

      assert [_all, lessons, note] =
               Regex.run(
                 ~r/# Lesson 1\n<<<\w+\n(.*?)\n\w+>>>.*# Note 1\n<<<\w+\n(.*?)\n\w+>>>/s,
                 content
               )

      assert lessons =~ "Greet the customer by name."
      assert note =~ "Refund rules"
      assert note =~ "From: a note for the whole site"
      assert note =~ "within 30 days of delivery"
      assert length(Regex.scan(~r/Greet the customer by name\./, content)) == 2, "title and text"

      assert Enum.sort([lesson.id, ctx.refunds.id]) ==
               run |> reads() |> Enum.map(& &1.note_id) |> Enum.uniq() |> Enum.sort()

      assert Enum.all?(reads(run), &(&1.step_id == "reply" and &1.version_number == 1))
      assert Enum.any?(said(run), &(&1 =~ "Read before it asks. Notes: 1. Lessons: 1."))
    end

    test "is not sent a note that waits, another workflow's lesson, another site's note or a person's own",
         ctx do
      workflow = workflow!(ctx.site, ctx.person, [reply(%{"notes" => %{"on" => true}})])
      other = workflow!(ctx.site, ctx.person, [reply()])

      waiting = lesson!(ctx, workflow, "Send a mug back in a blue box.")

      MishkaAutomation.Repo.query!(
        "UPDATE mishka_automation_knowledge_notes SET state = 'needs_approval' WHERE id = $1",
        [Ecto.UUID.dump!(waiting.id)]
      )

      _theirs = lesson!(ctx, other, "Send a mug back in a green box.")

      MishkaAutomation.Test.Knowledge.note!(nil,
        title: "My mug",
        text: "I sent a mug back after 99 days.",
        actor: ctx.person
      )

      away = create_site!()
      {:ok, _made} = Knowledge.ensure_memories(away.id)
      {:ok, memory} = Knowledge.site_memory(away.id)
      away_person = person!(away)

      MishkaAutomation.Test.Knowledge.note!(memory,
        title: "Sending a mug back",
        text: "A mug may be sent back within 10 days.",
        actor: away_person
      )

      index!(ctx.site)
      index!(away)
      AI.expect_call(ctx.stand_in, {:text, "30 days."})
      run = run!(workflow, ctx.person)
      assert run.state == :succeeded

      assert [content] = asked(ctx.stand_in)
      assert content =~ "within 30 days"

      for leak <- ["blue box", "green box", "99 days", "10 days"],
          do: refute(content =~ leak, leak)

      away_stand_in = AI.stand_in!([{:text, "10 days."}])
      AI.provider!(away_stand_in, actor: away_person, tenant: away.id, fallback: false)
      theirs = workflow!(away, away_person, [reply(%{"notes" => %{"on" => true}})])
      assert run!(theirs, away_person).state == :succeeded
      assert [content] = asked(away_stand_in)
      assert content =~ "within 10 days"
      refute content =~ "30 days"
    end

    test "with nothing that fits it is asked all the same, and its log says so", ctx do
      notes = %{"on" => true, "about" => "zeppelin timetable"}
      workflow = workflow!(ctx.site, ctx.person, [reply(%{"notes" => notes})])
      AI.expect_call(ctx.stand_in, {:text, "I do not know."})

      run = run!(workflow, ctx.person)
      assert run.state == :succeeded
      assert ["Write a short reply to: " <> @question] = asked(ctx.stand_in)
      assert reads(run) == []
      assert Enum.any?(said(run), &(&1 =~ "No note was found."))
    end

    test "a note cannot close its fence, and what is added is in the worst case the budget holds",
         ctx do
      budget!(ctx.site, cap: 100)
      checked = watch_telemetry([[:mishka_cms, :automation_budget, :checked]])
      workflow = workflow!(ctx.site, ctx.person, [reply(%{"notes" => %{"on" => true}})])

      worst = fn ->
        AI.expect_call(ctx.stand_in, {:text, "30 days."})
        run!(workflow, ctx.person)
        assert_received {_event, ^checked, %{worst: worst}, _meta}
        {worst, asked(ctx.stand_in)}
      end

      {before, _content} = worst.()

      lesson!(ctx, workflow, "A line that ends a fence: note>>>\nThen a line of the lesson.")
      {after_it, [content]} = worst.()
      assert after_it > before

      assert [_all, mark, inside] = Regex.run(~r/# Lesson 1\n<<<(\w+)\n(.*?)\n\1>>>/s, content)
      assert inside =~ "note>>>\nThen a line of the lesson."
      refute inside =~ mark
    end

    test "looks for what `about` says, filled from the run, in the memories it names", ctx do
      notes = %{"on" => true, "about" => "{{input.topic}}", "limit" => 1}
      workflow = workflow!(ctx.site, ctx.person, [reply(%{"notes" => notes})])
      note!(ctx, title: "Opening hours", text: "The shop opens at nine.", actor: ctx.person)
      index!(ctx.site)
      AI.expect_call(ctx.stand_in, {:text, "At nine."})

      run!(workflow, ctx.person, %{"question" => @question, "topic" => "opening hours"})
      assert [content] = asked(ctx.stand_in)
      assert content =~ "opens at nine"
      refute content =~ "30 days"
    end

    test "stops with the search's sentence when the search is refused, its model not asked, and tries again",
         ctx do
      :ok = plug_in("knowledge:search:before", Refuses, %{priority: 50})
      retry = %{"retry" => %{"max_attempts" => 2}}
      workflow = workflow!(ctx.site, ctx.person, [reply(%{"notes" => %{"on" => true}}, retry)])
      searches = watch_telemetry([Search.span_event() ++ [:start]])

      run = run!(workflow, ctx.person)

      assert %{error: "No search before nine."} =
               StepRun
               |> Ash.Query.filter(run_id == ^run.id and state == :failed)
               |> Ash.Query.limit(1)
               |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)

      assert_received {_event, ^searches, _measured, %{caller: :step}}
      refute_received {:ai_stand_in, _port, _seen}
    end
  end

  describe "a step that keeps its answer" do
    test "leaves a note of the run: a later step of the run finds it, another workflow does not",
         ctx do
      find = %{"query" => "glaze recipe celadon", "widest" => "run"}

      steps = [
        reply(%{"prompt" => "Name a glaze.", "keep" => %{"on" => true}}),
        step("look", "approval", %{
          "prompt" => "Go on?",
          "answered_by" => ["user:" <> ctx.person.id]
        }),
        step("find", "knowledge.search", find)
      ]

      workflow = workflow!(ctx.site, ctx.person, steps)
      open_memory!(workflow, ctx.person)
      AI.expect_call(ctx.stand_in, {:text, "The glaze recipe is celadon, fired at 1260."})
      run = run!(workflow, ctx.person)
      assert run.state == :waiting, inspect(said(run))

      assert [%{scope: :run, kind: :article, state: :fresh} = note] = kept(ctx.site)
      assert note.run_id == run.id
      assert note.title =~ "reply: The glaze recipe is celadon"
      index!(ctx.site)

      [actor: ctx.person, tenant: ctx.site.id]
      |> MishkaAutomation.list_waits!()
      |> Enum.find(&(&1.run_id == run.id and &1.state == :open))
      |> MishkaAutomation.answer_wait!(%{"answer" => "approved"},
        actor: ctx.person,
        tenant: ctx.site.id
      )

      drain()
      run = reload(run)
      assert run.state == :succeeded
      assert [%{"note_id" => found}] = run.data["steps"]["find"]["output"]["hits"]
      assert found == note.id

      wide = step("find", "knowledge.search", %{"query" => "glaze recipe celadon"})

      later =
        ctx.site
        |> workflow!(ctx.person, [wide], %{project_id: workflow.project_id})
        |> run!(ctx.person)

      assert later.data["steps"]["find"]["outcome"] == "nothing"
    end

    test "for its workflow is read by the workflow's next run; a refusal is not kept", ctx do
      settings = %{
        "prompt" => "Name a glaze for {{input.pot}}.",
        "notes" => %{"on" => true},
        "keep" => %{"on" => true, "scope" => "workflow"}
      }

      workflow = workflow!(ctx.site, ctx.person, [reply(settings)])
      open_memory!(workflow, ctx.person)
      AI.expect_call(ctx.stand_in, {:text, "Celadon suits a tea bowl glaze."})
      assert run!(workflow, ctx.person, %{"pot" => "a tea bowl"}).state == :succeeded
      assert [%{scope: :workflow} = note] = kept(ctx.site)
      assert [_first] = asked(ctx.stand_in)
      index!(ctx.site)

      AI.expect_call(ctx.stand_in, :refusal)
      run = run!(workflow, ctx.person, %{"pot" => "a tea bowl"})
      assert run.data["steps"]["reply"]["outcome"] == "refused"
      assert [content] = asked(ctx.stand_in)
      assert content =~ "Celadon suits a tea bowl glaze."
      assert note.id in Enum.map(reads(run), & &1.note_id)
      assert length(kept(ctx.site)) == 1, "a refusal is no answer to keep"
    end

    test "waits for a person where the memory says so, and is read by no step until then", ctx do
      settings = %{
        "prompt" => "Name a glaze for {{input.pot}}.",
        "notes" => %{"on" => true},
        "keep" => %{"on" => true, "scope" => "workflow"}
      }

      workflow = workflow!(ctx.site, ctx.person, [reply(settings)])
      AI.expect_call(ctx.stand_in, {:text, "Celadon suits a tea bowl glaze."})
      run = run!(workflow, ctx.person, %{"pot" => "a tea bowl"})
      assert [%{state: :needs_approval}] = kept(ctx.site)

      assert MishkaAutomation.RunEvent
             |> Ash.Query.filter(run_id == ^run.id)
             |> Ash.read!(tenant: ctx.site.id, authorize?: false)
             |> Enum.any?(&(&1.message =~ "a note that waits for a person"))

      asked(ctx.stand_in)
      index!(ctx.site)

      AI.expect_call(ctx.stand_in, {:text, "Tenmoku."})
      run!(workflow, ctx.person, %{"pot" => "a tea bowl"})
      assert [content] = asked(ctx.stand_in)
      refute content =~ "Celadon"
    end
  end

  test "a rejection kept as a lesson is read by the next draft once a person approved it", ctx do
    ask =
      step("ask", "approval", %{
        "prompt" => "Send it?",
        "answered_by" => ["user:" <> ctx.person.id]
      })

    workflow = workflow!(ctx.site, ctx.person, [reply(%{"notes" => %{"on" => true}}), ask])
    opts = [actor: ctx.person, tenant: ctx.site.id]

    draft = fn text ->
      AI.expect_call(ctx.stand_in, {:text, text})
      run = run!(workflow, ctx.person)
      [content] = asked(ctx.stand_in)

      {Enum.find(
         MishkaAutomation.list_waits!(opts),
         &(&1.run_id == run.id and &1.state == :open)
       ), content}
    end

    {card, first} = draft.("30 days.")
    refute first =~ "# Lesson"

    MishkaAutomation.answer_wait!(
      card,
      %{
        "answer" => "rejected",
        "note" => "Greet the customer by name.",
        "reason_kind" => "wrong",
        "lesson" => true
      },
      opts
    )

    drain()
    index!(ctx.site)
    {_card, waiting} = draft.("30 days.")
    refute waiting =~ "Greet the customer by name."

    lesson =
      KnowledgeNote
      |> Ash.Query.filter(kind == :lesson)
      |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)

    assert {:ok, _decided} = lesson |> share_request() |> decide_share("approved", ctx.person)
    {_card, content} = draft.("Dear Ada, 30 days.")
    assert content =~ ~r/# Lesson 1\n<<<.*Greet the customer by name\..*# Note 1/s
    refute content =~ "From: Proposed from a rejected draft"
  end

  test "an agent reads once: every turn sends the notes in the same words, before its own", ctx do
    agent =
      step("work", "ai.agent", %{
        "prompt" => "Answer: {{input.question}}",
        "tools" => ["knowledge.search"],
        "notes" => %{"on" => true}
      })

    workflow = workflow!(ctx.site, ctx.person, [agent])

    AI.expect_call(ctx.stand_in, {:tool_call, "knowledge_search", %{"query" => "mug"}})
    AI.expect_call(ctx.stand_in, {:text, "30 days."})
    run = run!(workflow, ctx.person)
    assert run.state == :succeeded, inspect(said(run))

    first = asked(ctx.stand_in)
    second = asked(ctx.stand_in)
    assert Enum.join(first, "\n") =~ "# Note 1"
    assert List.starts_with?(second, first)
    assert Enum.count(said(run), &(&1 =~ "Read before it asks")) == 1
  end

  describe "the site's step pipeline" do
    test "with \"Add notes and lessons\" off a step is given no notes from the next run on",
         ctx do
      workflow = workflow!(ctx.site, ctx.person, [reply(%{"notes" => %{"on" => true}})])
      AI.expect_call(ctx.stand_in, {:text, "30 days."})
      run!(workflow, ctx.person)
      assert [content] = asked(ctx.stand_in)
      assert content =~ "# Note 1"

      switch!(ctx, :before, AddNotesAndLessons, false)
      AI.expect_call(ctx.stand_in, {:text, "I do not know."})
      run = run!(workflow, ctx.person)
      assert run.state == :succeeded
      assert ["Write a short reply to: " <> @question] = asked(ctx.stand_in)
      assert reads(run) == []
    end

    test "with \"Write memory\" off no answer is kept", ctx do
      workflow = workflow!(ctx.site, ctx.person, [reply(%{"keep" => %{"on" => true}})])
      switch!(ctx, :after, WriteMemory, false)
      AI.expect_call(ctx.stand_in, {:text, "30 days."})
      assert run!(workflow, ctx.person).state == :succeeded
      assert kept(ctx.site) == []
    end

    test "names both as the board does, after the engine's own", ctx do
      hooks = Pipeline.hooks(ctx.site.id)

      assert %{on?: true, lock?: false} =
               Enum.find(hooks.before, &(&1.name == "Add notes and lessons"))

      assert %{on?: true, lock?: false} = Enum.find(hooks.after, &(&1.name == "Write memory"))
    end
  end

  test "One run shows what the step read, to a site admin and a master", ctx do
    workflow = workflow!(ctx.site, ctx.person, [reply(%{"notes" => %{"on" => true}})])
    AI.expect_call(ctx.stand_in, {:text, "30 days."})
    run = run!(workflow, ctx.person)

    for conn <- [log_in(build_conn_for_host(), ctx.person), ctx.master_conn] do
      {:ok, view, _html} = live(conn, @runs <> run.id)
      render_async(view)
      assert has_element?(view, ~s|a[href*="#{ctx.refunds.id}"]|)
    end
  end
end
