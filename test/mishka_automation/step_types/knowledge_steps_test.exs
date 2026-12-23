# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypes.KnowledgeSearchContractTest do
  @moduledoc "Search Knowledge (`knowledge.search`, #241) keeps the step type contract."
  use MishkaAutomation.Test.Case, async: false

  use MishkaAutomation.Test.StepTypeCase,
    module: MishkaAutomation.StepType.KnowledgeSearch,
    output: %{"mode" => "words", "count" => 0, "hits" => [], "text" => ""}
end

defmodule MishkaAutomation.StepTypes.KnowledgeSaveContractTest do
  @moduledoc "Keep a note (`knowledge.save`, #241) keeps the step type contract."
  use MishkaAutomation.Test.Case, async: false

  use MishkaAutomation.Test.StepTypeCase,
    module: MishkaAutomation.StepType.KnowledgeSave,
    output: %{"title" => "Asked", "scope" => "workflow", "memory_id" => "m", "tags" => []}
end

defmodule MishkaAutomation.StepTypes.KnowledgeReadFileContractTest do
  @moduledoc "Read a file (`knowledge.read_file`, #317) keeps the step type contract."
  use MishkaAutomation.Test.Case, async: false

  use MishkaAutomation.Test.StepTypeCase,
    module: MishkaAutomation.StepType.KnowledgeReadFile,
    output: %{"title" => "Planning", "text" => "We ship.", "source" => "planning.txt"}
end

defmodule MishkaAutomation.StepTypes.KnowledgeStepsTest do
  @moduledoc """
  Knowledge's three step types (#241, #317): the Knowledge shelf and its types arrive on their
  events, their settings are checked, the memories a step reads and writes follow the step and
  its workflow, a search runs in a memory run, a note takes its tags, summary and link from the
  run, and a file is read as the run's person.
  """
  # The step types are plugins on global events.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge, only: [memory!: 2, note!: 2, index!: 1, media_file!: 3]

  alias MishkaAutomation.{Knowledge, Plugins}
  alias MishkaAutomation.Knowledge.{RunReaders, Search}
  alias MishkaAutomation.StepFamily
  alias MishkaAutomation.StepType.{KnowledgeReadFile, KnowledgeSave, KnowledgeSearch}
  alias MishkaAutomation.Test.StepTypeCase

  setup :automation_site

  test "the three types arrive on automation:step_types and sit on the Knowledge shelf" do
    assert {:ok, KnowledgeSearch} = Plugins.fetch(:step_types, "knowledge.search")
    assert {:ok, KnowledgeSave} = Plugins.fetch(:step_types, "knowledge.save")
    assert {:ok, KnowledgeReadFile} = Plugins.fetch(:step_types, "knowledge.read_file")
    assert StepFamily.Knowledge in Plugins.all(:step_families)

    assert %{kind: :tool, effect: :none, repeat: :harmless, memory: true} =
             Plugins.values(KnowledgeSearch)

    assert Plugins.values(KnowledgeSearch).outcomes == ["found", "nothing"]

    assert %{effect: :undoable, repeat: :ours, memory: false, outcomes: ["saved"]} =
             Plugins.values(KnowledgeSave)

    assert StepFamily.Knowledge.member?(KnowledgeSearch.info())
    refute StepFamily.Knowledge.member?(MishkaAutomation.StepType.Log.info())
  end

  test "a search asks a question, reads no wider than a scope and at most 50 hits" do
    assert {:ok, %{widest: "site", limit: 8, memory_ids: []}} =
             KnowledgeSearch.Settings.builder(%{"query" => " refunds "})

    assert {:error, _} = KnowledgeSearch.Settings.builder(%{"query" => ""})
    assert {:error, _} = KnowledgeSearch.Settings.builder(%{"query" => "a", "widest" => "galaxy"})
    assert {:error, _} = KnowledgeSearch.Settings.builder(%{"query" => "a", "limit" => 51})

    assert {:error, _} =
             KnowledgeSearch.Settings.builder(%{"query" => "a", "memory_ids" => ["not-an-id"]})
  end

  test "a note has a title and a text or a link, a scope and tags it can hold" do
    assert {:ok, settings} =
             KnowledgeSave.Settings.builder(%{
               "title" => "Asked",
               "text" => "x",
               "tags" => [" A "]
             })

    assert %{scope: "workflow", tags: ["a"]} = settings
    assert KnowledgeSave.check_settings(settings) == :ok

    {:ok, link_only} =
      KnowledgeSave.Settings.builder(%{"title" => "Page", "link" => "https://example.com/a"})

    assert KnowledgeSave.check_settings(link_only) == :ok

    {:ok, empty} = KnowledgeSave.Settings.builder(%{"title" => "Nothing"})
    assert {:error, _sentence} = KnowledgeSave.check_settings(empty)
    assert {:error, _} = KnowledgeSave.Settings.builder(%{"title" => "x", "scope" => "everyone"})
    assert {:error, _} = KnowledgeSave.Settings.builder(%{"title" => "x", "link" => "not a link"})
  end

  test "a link and a tag are typed, or are a value of the run" do
    build = &KnowledgeSave.Settings.builder(Map.merge(%{"title" => "x", "text" => "y"}, &1))

    assert {:ok, %{link: "{{input.url}}", tags: ["{{steps.facts.output.tags}}"]}} =
             build.(%{"link" => "{{input.url}}", "tags" => ["{{steps.facts.output.tags}}"]})

    assert {:error, _} = build.(%{"link" => "javascript:alert(1)"})
    assert {:error, _} = build.(%{"tags" => [String.duplicate("a", 41)]})
  end

  test "a note's tags, summary and link come from the run, cut to what a note takes", ctx do
    {:ok, settings} =
      KnowledgeSave.Settings.builder(%{
        "title" => "{{steps.facts.output.title}}",
        "text" => "{{steps.facts.output.text}}",
        "summary" => "{{steps.facts.output.summary}}",
        "link" => "{{input.url}}",
        "tags" => ["{{steps.facts.output.tags}}", "Kept"]
      })

    facts = %{
      "title" => String.duplicate("t", 250),
      "text" => "All of it.",
      "summary" => " In short. ",
      "tags" => ["Prices", "prices", 7, " ", String.duplicate("a", 41), "Kept"]
    }

    run = fn facts, url ->
      input = %{
        "input" => %{"url" => url},
        "steps" => %{"facts" => %{"output" => facts}}
      }

      KnowledgeSave.run(%{settings: settings, input: input}, of_a_run(ctx, "keep"))
    end

    assert {:ok, %{effects: [%{payload: %{"note" => note}}]}} =
             run.(facts, "https://example.com/a")

    assert note["title"] == String.duplicate("t", 200)
    assert {note["summary"], note["tags"]} == {"In short.", ["prices", "kept"]}
    assert note["source"] == "https://example.com/a"

    assert {:ok, %{effects: [%{payload: %{"note" => bare}}]}} =
             run.(Map.delete(facts, "summary"), nil)

    assert {bare["summary"], bare["source"]} == {nil, nil}

    for gone <- ["title", "text"] do
      assert {:error, %{message: said}} = run.(Map.delete(facts, gone), nil)
      assert said =~ "The note has no #{gone}"
    end
  end

  test "a file is read as the run's person: its words, or why it was not", ctx do
    person =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:runtime:media"],
        site_id: ctx.site.id
      )

    file = media_file!(ctx.site, "planning.txt", "We ship on Friday.")
    {:ok, settings} = KnowledgeReadFile.Settings.builder(%{"file" => "{{input.file}}"})

    read = fn id ->
      KnowledgeReadFile.run(
        %{settings: settings, input: %{"input" => %{"file" => id}}},
        of_a_run(%{ctx | admin: person}, "read")
      )
    end

    assert {:ok, %{outcome: "read", output: output}} = read.(file.id)
    assert %{"text" => "We ship on Friday.", "seconds" => nil} = output

    other = create_site!()
    theirs = media_file!(other, "planning.txt", "We ship on Friday.")

    assert {:error, %{message: said, retryable: false}} = read.(theirs.id)
    assert said =~ "not in the media library of this site"

    assert {:error, %{message: "Choose a file first."}} = read.(nil)
  end

  # The context of the step `id` of a run of the context's project, as its admin.
  defp of_a_run(ctx, id) do
    workflow =
      create_workflow!(%{project_id: ctx.project.id}, actor: ctx.admin, tenant: ctx.site.id)

    StepTypeCase.context(site_id: ctx.site.id, actor: ctx.admin, step_id: id)
    |> Map.merge(%{
      memory: true,
      origin: %{workflow_id: workflow.id, run_id: "run-key", depth: 0},
      knowledge: %{"reads" => []}
    })
  end

  test "a search runs in a memory run, as the run's person, with no run to keep reads in", ctx do
    ref = watch_telemetry([Search.span_event() ++ [:start], RunReaders.event()])
    {:ok, memory} = Knowledge.site_memory(ctx.site.id)
    note!(memory, title: "Refund policy", text: "Refunds take fourteen days.", actor: ctx.admin)
    index!(ctx.site)

    draft = %{
      "meta" => %{"name" => "Answers"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [
        %{
          "id" => "ask",
          "group" => "g",
          "type" => "knowledge.search",
          "name" => "Ask",
          "settings" => %{"query" => "refunds"}
        }
      ]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))

    context =
      StepTypeCase.context(site_id: ctx.site.id, actor: ctx.admin, step_id: "ask")
      |> Map.merge(%{
        memory: true,
        run_id: "run-key",
        origin: %{workflow_id: workflow.id, run_id: "run-key", depth: 0},
        knowledge: %{"reads" => [memory.id]}
      })

    {:ok, settings} = KnowledgeSearch.Settings.builder(%{"query" => "how long refunds take"})

    assert {:ok, %{outcome: "found", output: %{"count" => 1, "hits" => [hit]} = output}} =
             KnowledgeSearch.run(%{settings: settings, input: %{}}, context)

    assert %{"title" => "Refund policy", "scope" => "site", "cite" => %{"version" => 1}} = hit
    assert output["text"] =~ "Refund policy:"

    site_id = ctx.site.id
    assert_received {_span, ^ref, _measure, %{caller: :step, site_id: ^site_id}}
    assert_received {_reader, ^ref, %{count: 1}, %{run_id: nil, kept: false}}
    assert Ash.read!(MishkaAutomation.KnowledgeRead, tenant: site_id, authorize?: false) == []
  end

  test "a file is not read by a step where the media library is never allowed, by either name",
       ctx do
    file = media_file!(ctx.site, "planning.txt", "We ship in March.")

    draft = %{
      "meta" => %{"name" => "Reads a file"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [
        %{
          "id" => "read",
          "group" => "g",
          "type" => "knowledge.read_file",
          "name" => "Read",
          "settings" => %{"file" => file.id}
        }
      ]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    {:ok, _rule} = MishkaAutomation.block_step("runtime:media:*", "No files.", opts(ctx))

    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()

    assert %{state: :cancelled, error: error} =
             Ash.get!(MishkaAutomation.Run, run.id, opts(ctx))

    assert error =~ "No files"

    for tool <- ["runtime:media:read", "runtime:media:by_type"],
        do: assert(MishkaAutomation.BlockRule.blocks?("knowledge.read_file", tool))
  end

  test "a search with no person, or outside a run, says so in a sentence", ctx do
    {:ok, settings} = KnowledgeSearch.Settings.builder(%{"query" => "refunds"})
    nobody = StepTypeCase.context(site_id: ctx.site.id)

    assert {:error, %{message: said, retryable: false}} =
             KnowledgeSearch.run(%{settings: settings, input: %{}}, nobody)

    assert said =~ "no person"
  end

  test "the memory picker offers only the memories the person may read, each with its database",
       ctx do
    shared = memory!(ctx.site, name: "Support", actor: ctx.admin)
    other = create_site!()
    stranger = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)
    theirs = memory!(other, name: "Theirs", actor: stranger)

    offered =
      MishkaAutomation.Builder.KnowledgeSetup.choices(%{site_id: ctx.site.id, actor: ctx.admin})

    assert {"Support · Built in (Postgres with pgvector)", shared.id} in offered
    refute Enum.any?(offered, fn {_name, id} -> id == theirs.id end)

    assert MishkaAutomation.Builder.KnowledgeSetup.choices(%{site_id: nil, actor: ctx.admin}) ==
             []
  end
end
