# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.RunWaitsTest do
  @moduledoc """
  The page of a run whose steps wait for a coding agent (#40): each step by its own name, also in a
  For each, who has its task and the way to it.
  """

  # Step types are plugged in on a global event, and the page's host is the node's.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.StandInAgent
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.CodingTask
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Test.Text

  setup :serve_localhost!
  setup :automation_site
  setup ctx, do: agent!(ctx, at_once: 5, name: "Desk")

  @each %{
    "key" => "each",
    "name" => "Each city",
    "mode" => "for_each"
  }

  defp waiting!(ctx, cities), do: waiting!(ctx, "input.cities", %{"cities" => cities})

  defp waiting!(ctx, items, input) do
    step = %{
      "id" => "ask",
      "type" => "agent.session",
      "name" => "Write it",
      "group" => "each",
      "settings" => %{"task" => "Say {{item}}"}
    }

    draft = %{
      "meta" => %{"name" => "Cities"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [Map.put(@each, "rules", %{"items" => items})],
      "steps" => [step]
    }

    opts = [tenant: ctx.site.id, actor: ctx.admin]
    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts)
    run = start_run!(%{workflow_id: workflow.id, input: input}, opts)
    drain()
    run
  end

  defp open(ctx, run) do
    {:ok, view, _html} =
      live(log_in(build_conn_for_host(), ctx.admin), Routes.run_path(run.id))

    _read = render_async(view)
    view
  end

  test "says who has the work and opens it, and not that a time is waited for", ctx do
    run = waiting!(ctx, ["Dubai", "Riyadh"])
    %{task_id: id} = take!(ctx.agent)
    view = open(ctx, run)

    panel = view |> element("[data-testid=run-panel][data-panel=outside]") |> render()
    words = Text.unmarked(panel)
    assert words =~ "Waits for a coding agent"
    assert words =~ "Write it"
    assert words =~ "The machine Desk has it."
    assert words =~ "Any machine may take it."
    refute words =~ "until its time"

    # Two waits of one step are told apart by what each asks.
    assert has_element?(view, "[data-testid=run-outside-title]", "Say Dubai")
    assert has_element?(view, "[data-testid=run-outside-title]", "Say Riyadh")

    assert has_element?(
             view,
             "[data-testid=run-outside-open][href='#{Routes.coding_job_path(id)}']"
           )
  end

  test "follows a claim while it is open", ctx do
    run = waiting!(ctx, ["Dubai"])
    view = open(ctx, run)
    assert Text.unmarked(render(view)) =~ "Any machine may take it."

    take!(ctx.agent)
    _heard = render_async(view)
    assert Text.unmarked(render(view)) =~ "The machine Desk has it."
  end

  test "says why no machine takes it, with the way to its settings for who may change them",
       ctx do
    commerce = create_project!([name: "Commerce"], actor: ctx.admin, tenant: ctx.site.id)
    run = waiting!(%{ctx | project: commerce}, ["Dubai"])
    view = open(ctx, run)

    assert Text.unmarked(render(view)) =~
             ~s(No paired machine that can take it works for the project &quot;Commerce&quot;.)

    refute Text.unmarked(render(view)) =~ "Any machine may take it"
    settings = Routes.machine_path(ctx.machine.id, "settings")
    assert has_element?(view, "[data-testid=run-outside-fix][href='#{settings}']", "Desk")
  end

  test "says why work from outside waits, until a person gives it to a machine", ctx do
    run = waiting!(ctx, ["Dubai"])

    [task] = Ash.read!(CodingTask, tenant: ctx.site.id, authorize?: false)
    task = Ash.Seed.update!(task, %{outside: true})
    view = open(ctx, run)

    assert Text.unmarked(render(view)) =~
             "it waits for a machine with a strict sandbox, or for a person who gives it to one machine"

    {:ok, _given} = CodingTask.change(task, :give, %{machine_id: ctx.machine.id}, ctx.admin)
    _heard = render_async(view)
    assert Text.unmarked(render(view)) =~ "It waits for the machine Desk."
  end

  describe "a decision card opens the coding job it is about" do
    defp card_page(ctx, card) do
      {:ok, view, _html} =
        live(log_in(build_conn_for_host(), ctx.admin), Routes.decisions_path(card.id))

      _read = render_async(view)
      view
    end

    defp cards!(ctx),
      do: MishkaAutomation.deck_waiting!(actor: ctx.admin, tenant: ctx.site.id)

    test "the job of the coding step before the one that asks, beside its run", ctx do
      draft = %{
        "meta" => %{"name" => "Fix it"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "main", "name" => "Main"}],
        "steps" => [
          %{
            "id" => "code",
            "type" => "agent.session",
            "name" => "Write it",
            "group" => "main",
            "settings" => %{
              "task" => "Say hello",
              "fields" => [
                %{"name" => "subject", "kind" => "text", "needed" => true},
                %{"name" => "excerpt", "kind" => "text", "needed" => false}
              ]
            }
          },
          %{
            "id" => "ask",
            "type" => "approval",
            "name" => "Look at it",
            "group" => "main",
            "settings" => %{"prompt" => "Is it good?", "answered_by" => ["role:publisher"]}
          }
        ]
      }

      opts = [tenant: ctx.site.id, actor: ctx.admin]
      workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts)
      _run = start_run!(%{workflow_id: workflow.id}, opts)
      drain()
      %{task_id: id} = take!(ctx.agent)

      # The agent is a stranger to whoever approves: nothing of its page may run or load in the admin.
      hostile =
        ~s|<p onclick="x()">Open</p><script>stolen()</script><a href="javascript:x()">Read</a>| <>
          ~s|<form action="/admin"><input name="q"></form><img src="https://evil.test/seen.png">|

      hand_in!(ctx.agent, id, %{
        "answer" => "Written.",
        "output" => %{"subject" => "News of May"},
        "files" => [
          %{
            "name" => "letter.md",
            "text" => String.duplicate("<p>The kiln is hot. </p>", 30) <> hostile
          }
        ]
      })

      drain()

      assert [card] = cards!(ctx)
      view = card_page(ctx, card)

      # Nobody says yes to words they did not see: the card holds what the agent handed in.
      handed = view |> element("[data-testid=card-handed-on]") |> render() |> Text.unmarked()
      assert handed =~ "From the step &quot;Write it&quot;"

      for words <- ["News of May", "letter.md", "The kiln is hot", "Written."],
          do: assert(handed =~ words)

      refute handed =~ id
      view |> element("[data-testid=chosen-look]", "Show all") |> render_click()
      assert has_element?(view, "[data-testid=drawer-look-row] p", "The kiln is hot")
      assert has_element?(view, "[data-testid=drawer-look-row] p", "Open")

      for bad <- ~w([onclick] script [href] form input img),
          do: refute(has_element?(view, "[data-testid=drawer-look-row] #{bad}"), bad)

      # What is approved is the text as it was written, and it can be read so.
      assert has_element?(view, "[data-testid=drawer-look-source] pre", hostile)

      run_page = open(ctx, %{id: card.run_id})
      assert has_element?(run_page, "[data-testid=run-card-question]", "Is it good?")

      assert has_element?(
               run_page,
               "[data-testid=run-card] ~ [data-testid=card-handed-on]",
               "News of May"
             )

      assert has_element?(
               view,
               "[data-testid=chosen-job][href='#{Routes.coding_job_path(id)}']",
               "Open the coding job"
             )

      assert has_element?(view, "[data-testid=chosen-run]")
    end

    test "the job whose agent asks, and no second link to the same page", ctx do
      _run = waiting!(ctx, ["Dubai"])
      %{task_id: id} = take!(ctx.agent)

      assert %{answer: "waiting"} =
               call!(ctx.agent, "tasks.ask", %{"task_id" => id, "what" => "Use curl"})

      assert [card] = cards!(ctx)
      view = card_page(ctx, card)
      path = Routes.coding_job_path(id)
      assert has_element?(view, "[data-testid=chosen-job][href^='#{path}']")
      refute has_element?(view, "[data-testid=chosen-extension-page]")

      # Under "Answered lately" it stands by its workflow, as every card does.
      view |> element("[data-testid=chosen-approve]") |> render_click()
      page = card_page(ctx, %{id: nil})
      page |> element("[data-testid=deck-tabs-answered]") |> render_click()
      assert has_element?(page, "[data-testid=lately-row]", "Cities")
    end
  end

  test "a list inside a value that is none names the group, not its key", ctx do
    run = waiting!(ctx, "input.trip.cities", %{"trip" => %{"cities" => "Dubai"}})
    %{error: error} = MishkaAutomation.get_run!(run.id, tenant: ctx.site.id, actor: ctx.admin)

    assert Text.unmarked(error) =~
             ~s("Each city: one run for each item" goes through input.trip.cities)
  end

  test "a run whose list is none does not start, and says which value it is", ctx do
    error = assert_raise Ash.Error.Invalid, fn -> waiting!(ctx, "Dubai") end
    assert %{errors: [%{field: "cities", message: message}]} = error
    assert Text.unmarked(message) =~ "Write it as JSON, such as"
  end
end
