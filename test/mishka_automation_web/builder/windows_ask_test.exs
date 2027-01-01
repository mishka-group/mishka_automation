# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.WindowsAskTest do
  @moduledoc """
  No window of the workflow editor drops what is typed in it: Cancel and Escape ask "Discard your
  changes?" once something was typed, and close at once before that. Cancel inside a window, which
  takes away only a form of it, asks too.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Leaving
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState

  @draft %{
    "triggers" => [%{"type" => "manual"}],
    "groups" => [
      %{"key" => "main", "name" => "Main", "x" => 40, "y" => 40},
      %{"key" => "next", "name" => "Next", "x" => 40, "y" => 400}
    ],
    "steps" => [
      %{
        "id" => "note",
        "group" => "main",
        "type" => "flow.log",
        "name" => "Note it",
        "settings" => %{"level" => "info", "message" => "Started"}
      },
      %{
        "id" => "wait",
        "group" => "next",
        "type" => "delay",
        "name" => "Wait",
        "settings" => %{"seconds" => 5}
      }
    ],
    "pipes" => [%{"from" => "main", "to" => "next"}]
  }

  @window "#pb-kind-window"

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_admin("windows@example.com")
    project = create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)
    opts = [actor: admin, tenant: site.id]
    workflow = create_workflow!(%{name: "Walk", project_id: project.id, draft: @draft}, opts)

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{workflow: workflow, opts: opts}
  end

  defp open(ctx, params \\ []) do
    {:ok, view, _html} = live(ctx.conn, Routes.builder_path(ctx.workflow.id, params))
    view
  end

  # Cancel closes the window at once, and asks first once `values` were typed in its form.
  defp assert_asks(view, opener, values) do
    opener.(view)
    cancel(view)
    refute asks?(view)
    refute has_element?(view, @window)

    opener.(view)
    view |> form(@window <> " form", %{"form" => values}) |> render_change()
    cancel(view)
    assert asks?(view)
    render_click(view, "question_cancel", %{})
    assert has_element?(view, @window)

    assert_close_asks(view, "pb-kind-window")
    render_click(view, "close_window", %{})
    render_submit(view, "question_confirm", %{})
    refute has_element?(view, @window)
  end

  defp cancel(view), do: view |> element(@window <> " button", "Cancel") |> render_click()

  defp press(id), do: &(&1 |> element(id) |> render_click())
  defp action(key), do: &render_click(&1, "kind_action", %{"key" => key})

  test "the windows of the bars ask", ctx do
    start_run!(%{workflow_id: ctx.workflow.id, sandbox: true}, ctx.opts)
    view = open(ctx)
    assert_asks(view, press("#pb-kind-stage-main"), %{"note" => "It writes a line"})
    assert_asks(view, action("rename"), %{"name" => "Another name"})
    assert_asks(view, action("save_template"), %{"name" => "A template"})
    assert_asks(view, action("add_pipe"), %{"name" => "Fine"})
    assert_asks(view, action("add_loop"), %{"name" => "Again"})
    assert_asks(view, press("#pb-kind-preview"), %{"input" => %{"input" => "Hello"}})
  end

  test "the windows a rail tab opens ask as those of the bars do", ctx do
    step = open(ctx, step: "note")
    assert_asks(step, press("#step-move"), %{"to" => "next"})

    group = open(ctx)

    group
    |> element("#pb-graph")
    |> render_hook("select", %{"type" => "container", "id" => "main"})

    assert_asks(group, press("#group-add-loop"), %{"name" => "Again"})
    assert_asks(group, press("#group-add-pipe"), %{"name" => "Fine"})
  end

  test "Cancel of a roll back's note asks, and so does another version's Roll back", ctx do
    start_run!(%{workflow_id: ctx.workflow.id, sandbox: true}, ctx.opts)
    {:ok, one} = MishkaAutomation.go_live(ctx.workflow, %{note: "One"}, ctx.opts)
    {:ok, two} = MishkaAutomation.go_live(one, %{note: "Two"}, ctx.opts)
    {:ok, _three} = MishkaAutomation.go_live(two, %{note: "Three"}, ctx.opts)

    view = open(ctx)
    render_click(view, "open_sheet", %{"tab" => "versions"})
    render_async(view)

    asked = "[data-testid=builder-roll-back-ask]"

    roll_back =
      &(view
        |> element(~s([id*="#{&1.live_version_id}"] [data-testid=builder-version-roll-back]))
        |> render_click())

    cancel = element(view, "[data-testid=builder-roll-back-cancel]")
    typed = &has_element?(view, ~s(#{asked} [name="form[reason]"][value="#{&1}"]))

    roll_back.(one)

    # Escape presses the button with this mark and leaves the History sheet open.
    assert has_element?(
             view,
             "[data-pb-modal] [data-testid=builder-roll-back-cancel][data-pb-cancel]"
           )

    view
    |> form(asked <> " form", %{"form" => %{"reason" => "Three broke it"}})
    |> render_change()

    for press <- [
          fn -> render_click(cancel) end,
          fn -> roll_back.(two) end
        ] do
      press.()
      assert asks?(view)
      render_click(view, "question_cancel", %{})
      assert typed.("Three broke it")
    end

    roll_back.(two)
    render_submit(view, "question_confirm", %{})
    settled(view)
    assert has_element?(view, asked)
    refute typed.("Three broke it")

    render_click(cancel)
    settled(view)
    refute has_element?(view, asked)
  end

  test "the Lower form of the Level drawer asks before its Cancel takes it away", ctx do
    view = open(ctx)
    action("level").(view)
    view |> element("[data-testid=builder-level-lower-open]") |> render_click()

    form = "[data-testid=builder-level-lower-form]"
    view |> form(form <> " form", %{"form" => %{"reason" => "It fails"}}) |> render_change()
    view |> element("[data-testid=builder-level-lower-cancel]") |> render_click()
    assert asks?(view)
    render_submit(view, "question_confirm", %{})
    settled(view)
    refute has_element?(view, form)
    assert has_element?(view, "[data-testid=builder-level]")
  end
end
