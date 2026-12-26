# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.ScriptApiTest do
  @moduledoc """
  `knowledge.search` and `knowledge.save` inside a workflow's Lua script step (#240,
  `MishkaAutomation.Knowledge.ScriptApi` on `"automation:script_api"`): the run's step reads as
  the run's person, with `caller: :lua`, and never reads a personal note (a script outside a run,
  the person's own test, does); a note it keeps is the run's, in its project's memory,
  and waits for a person; another site's notes are never found.
  """
  # The script API is a plugin on a global event.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge, only: [note!: 2, index!: 1]

  alias MishkaAutomation.{Knowledge, KnowledgeNote, KnowledgeRead, Script}
  alias MishkaAutomation.Knowledge.Search

  setup :automation_site

  @draft %{
    "meta" => %{"name" => "Answers"},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "all", "name" => "All"}],
    "steps" => [
      %{
        "id" => "one",
        "group" => "all",
        "type" => "condition",
        "name" => "One",
        "settings" => %{"rules" => [%{"path" => "trigger.type", "op" => "not_empty"}]}
      }
    ]
  }

  setup ctx do
    opts = opts(ctx)
    {:ok, memory} = Knowledge.site_memory(ctx.site.id)
    {:ok, _made} = Knowledge.ensure_memories(ctx.site.id)
    workflow = published_workflow!(%{project_id: ctx.project.id, draft: @draft}, opts)
    run = start_run!(%{workflow_id: workflow.id}, opts)

    other = create_site!()
    {:ok, theirs} = Knowledge.site_memory(other.id)
    stranger = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    note!(memory, title: "Refund policy", text: "Refunds take fourteen days.", actor: ctx.admin)
    note!(theirs, title: "Their refunds", text: "Refunds take ninety days.", actor: stranger)
    index!(ctx.site)

    %{run: run}
  end

  defp script(ctx, code, actor \\ :admin),
    do:
      Script.run(code,
        site_id: ctx.site.id,
        actor: if(actor == :admin, do: ctx.admin, else: actor),
        run_id: ctx.run.id,
        step_id: "one"
      )

  test "a script step searches as its run, caller :lua, and the run keeps what it read", ctx do
    ref = watch_telemetry([Search.span_event() ++ [:start]])

    assert {:ok, %{result: %{"count" => 1, "title" => "Refund policy", "version" => 1}}} =
             script(ctx, ~S"""
             local found = assert(knowledge.search("refunds", { limit = 3 }))
             return { count = #found.hits, title = found.hits[1].title, version = found.hits[1].cite.version }
             """)

    assert_receive {_span, ^ref, _measure, %{caller: :lua, site_id: site_id}}
    assert site_id == ctx.site.id

    assert [%{title: "Refund policy", step_id: "one"}] =
             Ash.read!(KnowledgeRead, tenant: ctx.site.id, authorize?: false)
  end

  test "a script inside a run never reads its person's personal notes; outside a run it does",
       ctx do
    note!(nil,
      title: "My refunds",
      text: "My refunds go through the blue form.",
      actor: ctx.admin
    )

    index!(ctx.site)

    code = ~S"""
    local found = assert(knowledge.search("refunds", { limit = 5 }))
    local titles = {}
    for i, hit in ipairs(found.hits) do titles[i] = hit.title end
    return { titles = titles }
    """

    assert {:ok, %{result: %{"titles" => ["Refund policy"]}}} = script(ctx, code)

    assert {:ok, %{result: %{"titles" => titles}}} =
             Script.run(code, site_id: ctx.site.id, actor: ctx.admin)

    assert Enum.sort(titles) == ["My refunds", "Refund policy"]
  end

  test "a script step keeps a note of its run in the project's memory, waiting for a person",
       ctx do
    assert {:ok, %{result: %{"id" => id, "state" => "needs_approval", "said" => said}}} =
             script(ctx, ~S"""
             return assert(knowledge.save({ title = "Asked today", text = "A customer asked about refunds." }))
             """)

    assert said =~ "until then search does not find it"

    note = Ash.get!(KnowledgeNote, id, tenant: ctx.site.id, authorize?: false, load: [:memory])

    assert %{scope: :run, added_through: :workflow, run_id: run_id, memory: memory} = note
    assert run_id == ctx.run.id
    assert memory.project_id == ctx.project.id
  end

  test "in a sandbox run a script's search reads and its save keeps nothing, within the site's limits",
       ctx do
    assert {:ok, %{result: %{"found" => 1, "saved" => saved}, log: log}} =
             Script.run(
               ~S"""
               local hits = assert(knowledge.search("refund", { limit = 3 }))
               local saved = assert(knowledge.save({ title = "Lua refund", text = "Lua refund note" }))
               return { found = #hits.hits, saved = saved }
               """,
               site_id: ctx.site.id,
               actor: ctx.admin,
               run_id: ctx.run.id,
               step_id: "one",
               given: %{sandbox: true}
             )

    assert %{"state" => "recorded", "title" => "Lua refund"} = saved
    assert Enum.any?(log, &(&1 =~ "recorded, not kept"))

    assert [%{title: "Refund policy"}] =
             Ash.read!(KnowledgeNote, tenant: ctx.site.id, authorize?: false)
  end

  test "a script is no way around what the site never allows a workflow", ctx do
    {:ok, _rule} = MishkaAutomation.block_step("knowledge.*", "A person keeps notes.", opts(ctx))

    assert {:ok, %{result: %{"found" => found, "saved" => saved}}} =
             script(ctx, ~S"""
             local _, found = knowledge.search("refunds", {})
             local _, saved = knowledge.save({ title = "Asked today", text = "About refunds." })
             return { found = found, saved = saved }
             """)

    assert found =~ "never allows a workflow to use knowledge.search"
    assert saved =~ "never allows a workflow to use knowledge.save"
    assert saved =~ "A person keeps notes."
    assert Ash.read!(KnowledgeRead, tenant: ctx.site.id, authorize?: false) == []
  end

  test "a script with no person to act as is told so, and nothing is kept", ctx do
    assert {:ok, %{result: %{"said" => said}}} =
             ctx
             |> Map.put(:admin, nil)
             |> script(~S"""
             local found, said = knowledge.search("refunds")
             local kept, why = knowledge.save({ title = "No", text = "No." })
             return { said = said, kept = kept == nil and why ~= nil }
             """)

    assert said =~ "no person"
    assert Ash.read!(KnowledgeNote, tenant: ctx.site.id, authorize?: false) |> length() == 1
  end
end
