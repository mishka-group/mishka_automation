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

defmodule MishkaAutomation.StepTypes.KnowledgeStepsTest do
  @moduledoc """
  Knowledge's two step types (#241): the Knowledge shelf and its two types arrive on their
  events, their settings are checked, the memories a step reads and writes follow the step and
  its workflow, and a search runs in a memory run.
  """
  # The step types are plugins on global events.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge, only: [memory!: 2, note!: 2, index!: 1]

  alias MishkaAutomation.{Knowledge, Plugins}
  alias MishkaAutomation.Knowledge.{RunReaders, Search}
  alias MishkaAutomation.StepFamily
  alias MishkaAutomation.StepType.{KnowledgeSave, KnowledgeSearch}
  alias MishkaAutomation.Test.StepTypeCase

  setup :automation_site

  test "both types arrive on automation:step_types and sit on the Knowledge shelf" do
    assert {:ok, KnowledgeSearch} = Plugins.fetch(:step_types, "knowledge.search")
    assert {:ok, KnowledgeSave} = Plugins.fetch(:step_types, "knowledge.save")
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
