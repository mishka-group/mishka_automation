# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.StepNotesTest do
  @moduledoc """
  The two hooks of the step pipeline over Knowledge (#314), "Add notes and lessons" and
  "Write memory", called as the engine calls them:

    * a step with both switches off passes untouched and costs no query, and a step a person's
      answer woke is not read for again;
    * one with notes on costs one read of the lessons, one insert of the lessons it read and the
      search's own queries;
    * the lessons are read nearest first, twenty at most, the log names what was left out, and one that is also a
      hit is given once;
    * an answer with no text, a failed answer and a sandbox run keep nothing.
  """
  # A run's rows, and a reader the node keeps for each run.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge, only: [note!: 2, index!: 1]
  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  require Ash.Query

  alias MishkaAutomation.Engine.Actor
  alias MishkaAutomation.Hooks.{AddNotesAndLessons, WriteMemory}
  alias MishkaAutomation.{Knowledge, KnowledgeMemory, KnowledgeRead}

  setup :automation_site

  setup ctx do
    {:ok, _made} = Knowledge.ensure_memories(ctx.site.id)

    memory =
      KnowledgeMemory
      |> Ash.Query.filter(origin == :project and project_id == ^ctx.project.id)
      |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)

    workflow =
      published_workflow!(
        %{
          project_id: ctx.project.id,
          draft: %{
            "meta" => %{"name" => "Answers"},
            "triggers" => [%{"type" => "manual"}],
            "groups" => [%{"key" => "g", "name" => "g"}],
            "steps" => [
              %{
                "id" => "reply",
                "group" => "g",
                "type" => "knowledge.search",
                "name" => "Reply",
                "settings" => %{"query" => "refund"}
              }
            ]
          }
        },
        opts(ctx)
      )

    run = start_run!(%{workflow_id: workflow.id, input: %{"question" => "refund"}}, opts(ctx))
    %{memory: memory, workflow: workflow, run: run}
  end

  defp call(ctx, settings, more \\ %{}) do
    Map.merge(
      %{
        step: %{
          "id" => "reply",
          "type" => "ai.generate",
          "name" => "Reply",
          "settings" => Map.merge(%{"prompt" => "Reply about: {{input.question}}"}, settings)
        },
        input: %{"input" => %{"question" => "how long a refund takes"}},
        context: %{
          run_id: ctx.run.id,
          site_id: ctx.site.id,
          step_id: "reply",
          actor: ctx.admin,
          sandbox: false,
          resume: nil
        },
        log: [],
        effects: [],
        stop: nil
      },
      more
    )
  end

  defp lesson!(ctx, text) do
    note!(ctx.memory,
      title: "Reviewer said: " <> text,
      text: text,
      kind: :lesson,
      scope: :workflow,
      workflow_id: ctx.workflow.id,
      project_id: ctx.project.id,
      actor: ctx.admin
    )
  end

  defp given(data), do: get_in(data, [:step, "settings", "notes", "given"])

  test "lessons and both switches off: untouched, and no query", ctx do
    off = %{"notes" => %{"lessons" => false}}

    for settings <- [
          off,
          %{"notes" => %{"on" => false, "lessons" => false}, "keep" => %{"on" => false}}
        ] do
      data = call(ctx, settings, %{output: %{"text" => "Yes."}, outcome: nil})
      assert {{:reply, ^data}, []} = queries(fn -> AddNotesAndLessons.call(data) end)
      assert {{:reply, ^data}, []} = queries(fn -> WriteMemory.call(data) end)
    end
  end

  test "a step a person's answer woke goes on from what it read, with no query", ctx do
    data = call(ctx, %{"notes" => %{"on" => true}})

    for resume <- [%{"answer" => "approved"}, %{"timeout" => true}] do
      woken = put_in(data.context.resume, resume)
      assert {{:reply, ^woken}, []} = queries(fn -> AddNotesAndLessons.call(woken) end)
    end
  end

  test "the lessons cost one read and one insert beside the search's own, newest first, twenty at most",
       ctx do
    note!(ctx.memory,
      title: "Refunds",
      text: "How long a refund takes: ten days.",
      actor: ctx.admin
    )

    for n <- 1..21, do: lesson!(ctx, "Tell how long a refund takes, rule #{n}.")
    index!(ctx.site)
    data = call(ctx, %{"notes" => %{"on" => true}})

    # The run's reader is made once for the job that runs it.
    Actor.lend(ctx.run.id, ctx.admin, fn ->
      {:reply, _first} = AddNotesAndLessons.call(data)
      {{:reply, new_data}, tables} = queries(fn -> AddNotesAndLessons.call(data) end)

      assert %{"lessons" => lessons, "notes" => notes} = given(new_data)

      assert for(n <- 21..2//-1, do: "Tell how long a refund takes, rule #{n}.") ==
               Enum.map(lessons, & &1["text"])

      # An older lesson that fits is found as a note; none of the twenty takes a note's place.
      assert ["Refunds", "Reviewer said: Tell how long a refund takes, rule 1."] ==
               notes |> Enum.map(& &1["title"]) |> Enum.sort()

      assert [%{level: "info", message: said}] = new_data.log

      assert unmarked(said) =~
               ~r/^Read before it asks. Notes: 2. Lessons: 20. 20 lessons read, 1 left out: a step reads 20 at most\./

      assert unmarked(said) =~
               ~s(Left out: "Reviewer said: Tell how long a refund takes, rule 1.")

      assert Enum.count(tables, &(&1 == "mishka_automation_knowledge_note_versions")) == 1
      assert Enum.count(tables, &(&1 == "mishka_automation_knowledge_reads")) == 2
      assert tables |> Enum.reject(&is_nil/1) |> length() == 8, inspect(tables)
    end)

    read =
      KnowledgeRead
      |> Ash.Query.filter(run_id == ^ctx.run.id)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    assert Enum.all?(read, &(&1.step_id == "reply" and &1.by_id == ctx.admin.id))
  end

  test "a lesson a trial put in its settings comes first, twenty at most with the approved ones",
       ctx do
    for n <- 1..20, do: lesson!(ctx, "Rule #{n}.")
    tried = %{"note_id" => Ash.UUIDv7.generate(), "title" => "Tried", "text" => "Tried."}
    data = call(ctx, %{"notes" => %{"on" => true, "given" => %{"lessons" => [tried]}}})

    Actor.lend(ctx.run.id, ctx.admin, fn ->
      {:reply, new_data} = AddNotesAndLessons.call(data)
      texts = Enum.map(given(new_data)["lessons"], & &1["text"])
      assert ["Tried.", "Rule 20." | _older] = texts
      assert length(texts) == 20
    end)
  end

  test "a prompt with a placeholder looks for what the run holds", ctx do
    note!(ctx.memory, title: "Refunds", text: "How long a refund takes.", actor: ctx.admin)
    index!(ctx.site)
    asked = %{"notes" => %{"on" => true}, "prompt" => "{{input.question}}"}
    assert {:reply, data} = AddNotesAndLessons.call(call(ctx, asked))
    assert [%{"title" => "Refunds"}] = given(data)["notes"]
  end

  describe "Write memory" do
    @keep %{"keep" => %{"on" => true}}

    test "keeps the answer once, as Keep a note does", ctx do
      data = call(ctx, @keep, %{output: %{"text" => "Ten days.\nSoon."}, outcome: nil})

      assert {:reply, %{effects: [%{kind: "knowledge.save"}], log: [%{message: said}]}} =
               WriteMemory.call(data)

      assert said =~ "a note that waits for a person"
    end

    test "keeps nothing of a failed answer, of an answer with no text, and of a sandbox run",
         ctx do
      refused = call(ctx, @keep, %{output: %{"text" => "No."}, outcome: "refused"})
      assert {:reply, ^refused} = WriteMemory.call(refused)

      empty = call(ctx, @keep, %{output: %{"text" => " "}, outcome: nil})
      assert {:reply, %{effects: [], log: [%{level: "warn"}]}} = WriteMemory.call(empty)

      tried = call(ctx, @keep, %{output: %{"text" => "Ten days."}, outcome: nil})
      tried = put_in(tried.context.sandbox, true)
      assert {:reply, %{effects: [], log: [%{level: "info"}]}} = WriteMemory.call(tried)
    end
  end
end
