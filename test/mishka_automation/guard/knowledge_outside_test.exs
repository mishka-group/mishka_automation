# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Guard.KnowledgeOutsideTest do
  @moduledoc """
  A note that holds words from outside the site (`from_outside`) is such words again for the run that finds it
  (`MishkaAutomation.Guard.Words`), by whichever way: the step "Search Knowledge", a tool, a script, or the notes a model step is
  given.
  """
  # The engine's jobs and the plugin events are every test's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge, only: [index!: 1, memory!: 2, note!: 2]
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.{API, KnowledgeNote, Project}
  alias MishkaAutomation.Knowledge.Capture
  alias MishkaAutomation.Knowledge.Source.Link
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.{AI, Obedient}
  alias MishkaAutomation.Test.Hooks.HubOperations
  alias MishkaAutomation.Tools
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions

  require Ash.Query

  @make {"hub_test-project-create", %{"input" => %{"name" => "Launch"}}}

  setup :automation_site
  setup :set_req_test_to_shared

  setup ctx do
    test = self()

    page = fn conn ->
      send(test, {:sent, conn.method})
      Req.Test.html(conn, "<html><body><p>Refunds take 14 days.</p></body></html>")
    end

    stub_net(page)
    Req.Test.stub(Link, page)

    %{memory: memory!(ctx.site, name: "Policies")}
  end

  defp step(id, type, settings),
    do: %{"id" => id, "group" => id, "type" => type, "name" => id, "settings" => settings}

  defp flow!(ctx, steps) do
    draft = %{
      "meta" => %{"name" => "Notes"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => for(%{"id" => id} <- steps, do: %{"key" => id, "name" => id}),
      "steps" => steps,
      "pipes" =>
        for(
          [%{"id" => from}, %{"id" => to}] <- Enum.chunk_every(steps, 2, 1, :discard),
          do: %{"from" => from, "to" => to}
        )
    }

    %{project_id: ctx.project.id, draft: draft}
    |> published_workflow!(opts(ctx))
    |> at_level!(4)
  end

  defp start!(ctx, workflow, words \\ :ours) do
    {:ok, run} =
      API.start_run(ctx.site.id, ctx.admin, workflow.id, %{"text" => "Refunds take 14 days."},
        words: words
      )

    drain()
    MishkaAutomation.get_run!(run.id, opts(ctx))
  end

  defp finds_and_sends(ctx) do
    flow!(ctx, [
      step("find", "knowledge.search", %{"query" => "refunds"}),
      step("send", "http", %{
        "url" => "https://chat.example/new",
        "method" => "POST",
        "body" => "{{steps.find.output.text}}"
      })
    ])
  end

  defp web_note!(ctx) do
    note =
      KnowledgeNote
      |> Ash.Changeset.for_create(
        :add,
        %{memory_id: ctx.memory.id, scope: :site, title: "Refunds", link: "https://a.example/r"},
        opts(ctx)
      )
      |> Ash.create!()

    index!(ctx.site)
    note
  end

  defp own_note!(ctx) do
    note = note!(ctx.memory, title: "Refunds", text: "Refunds take 14 days.", actor: ctx.admin)
    index!(ctx.site)
    note
  end

  defp kept(ctx), do: Ash.read!(KnowledgeNote, tenant: ctx.site.id, authorize?: false)

  test "a note read from the web holds such words, one a person wrote or pasted does not", ctx do
    assert %{from_outside: true} = web_note!(ctx)
    assert %{from_outside: false} = own_note!(ctx)

    {:ok, _capture} = Capture.start("link", %{url: "https://b.example/page"}, ctx.admin)
    drain()
    {:ok, _capture} = Capture.start("text", %{text: "We ship on Mondays."}, ctx.admin)
    drain()

    assert [%{from_outside: true}] =
             for(%{kind: :web_page} = n <- kept(ctx), n.scope == :personal, do: n)

    assert [%{from_outside: false}] =
             for(%{kind: :article} = n <- kept(ctx), n.scope == :personal, do: n)
  end

  test "an edit by a person leaves it as it is", ctx do
    edited =
      ctx
      |> web_note!()
      |> Ash.Changeset.for_update(:edit, %{title: "Refunds, shorter"}, opts(ctx))
      |> Ash.update!()

    assert edited.from_outside
  end

  test "a run nobody outside started asks before it sends on a note that holds such words", ctx do
    web_note!(ctx)
    run = start!(ctx, finds_and_sends(ctx))

    assert run.state == :waiting
    assert [%{"door" => "knowledge.search"}] = run.data["steps"]["find"]["touched"]
    refute_received {:sent, "POST"}
  end

  test "a note a person wrote is sent on alone", ctx do
    own_note!(ctx)
    run = start!(ctx, finds_and_sends(ctx))

    assert run.state == :succeeded
    refute is_map_key(run.data["steps"]["find"], "touched")
    assert_received {:sent, "POST"}
  end

  test "a note a run keeps of such words holds them for the run after it", ctx do
    keep = fn words ->
      workflow =
        flow!(ctx, [
          step("keep", "knowledge.save", %{
            "title" => "Refunds",
            "text" => "{{input.text}}",
            "scope" => "site",
            "memory_id" => ctx.memory.id
          })
        ])

      assert start!(ctx, workflow, words).state == :succeeded
    end

    keep.(:ours)
    assert [%{from_outside: false}] = kept(ctx)
    keep.({:outside, "Nina"})
    assert [false, true] = ctx |> kept() |> Enum.map(& &1.from_outside) |> Enum.sort()
  end

  test "a script that found such a note answers in such words", ctx do
    script =
      step("find", "script.lua", %{
        "code" => ~s|return knowledge.search("refunds").hits[1].passage|
      })

    own_note!(ctx)
    run = start!(ctx, flow!(ctx, [script]))
    refute is_map_key(run.data["steps"]["find"], "touched")

    web_note!(ctx)
    run = start!(ctx, flow!(ctx, [script]))
    assert [%{"door" => "script.lua"}] = run.data["steps"]["find"]["touched"]
  end

  test "a script that keeps what it found in such a note keeps it as such words", ctx do
    web_note!(ctx)

    script =
      step("keep", "script.lua", %{
        "code" => ~S"""
        local found = assert(knowledge.search("refunds"))
        return assert(knowledge.save({ title = "Copy", text = found.hits[1].passage }))
        """
      })

    assert start!(ctx, flow!(ctx, [script])).state == :succeeded
    assert %{from_outside: true} = ctx |> kept() |> Enum.find(&(&1.title == "Copy"))
  end

  describe "a model step" do
    setup ctx do
      :ok = plug_in(Operation.event(), HubOperations)
      :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
      stand_in = AI.stand_in!()
      AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id)

      for name <- ["knowledge.search", "hub_test:project:create"] do
        tool = Tools.of(name, ctx.site.id)
        {:ok, _rule} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, tool, :alone)
      end

      %{stand_in: stand_in}
    end

    defp agent(settings) do
      step(
        "agent",
        "ai.agent",
        Map.merge(%{"prompt" => "Plan the refunds page", "max_tokens" => 128}, settings)
      )
    end

    # The projects the agent's tool made.
    defp launched(ctx) do
      Project
      |> Ash.Query.filter(name in ["Launch", "Launch 2"])
      |> Ash.count!(tenant: ctx.site.id, authorize?: false)
    end

    test "an agent that found such a note asks before a tool that changes something", ctx do
      workflow =
        flow!(ctx, [agent(%{"tools" => ["knowledge.search", "hub_test:project:create"]})])

      find = {"knowledge-search", %{"input" => %{"query" => "refunds"}}}

      own_note!(ctx)
      for turn <- [[find], [@make]], do: AI.expect_call(ctx.stand_in, Obedient.turn(turn))
      AI.expect_call(ctx.stand_in, {:text, "Done."})
      assert start!(ctx, workflow).state == :succeeded
      assert launched(ctx) == 1

      web_note!(ctx)
      another = {"hub_test-project-create", %{"input" => %{"name" => "Launch 2"}}}
      for turn <- [[find], [another]], do: AI.expect_call(ctx.stand_in, Obedient.turn(turn))
      assert start!(ctx, workflow).state == :waiting
      assert launched(ctx) == 1
    end

    test "an agent given such a note before it asks does so too", ctx do
      workflow =
        flow!(ctx, [
          agent(%{
            "tools" => ["hub_test:project:create"],
            "notes" => %{"on" => true, "about" => "refunds"}
          })
        ])

      web_note!(ctx)
      AI.expect_call(ctx.stand_in, Obedient.turn([@make]))
      assert start!(ctx, workflow).state == :waiting
      assert launched(ctx) == 0
    end

    test "what a model wrote after such a note is such words", ctx do
      write =
        step("write", "ai.generate", %{
          "prompt" => "Say how refunds work",
          "max_tokens" => 128,
          "notes" => %{"on" => true, "about" => "refunds"},
          "keep" => %{"on" => true}
        })

      web_note!(ctx)
      AI.expect_call(ctx.stand_in, {:text, "In 14 days."})
      run = start!(ctx, flow!(ctx, [write]))
      assert [%{"door" => "ai.generate"}] = run.data["steps"]["write"]["touched"]
      assert [%{from_outside: true}] = for(%{run_id: id} = n <- kept(ctx), id == run.id, do: n)
    end
  end
end
