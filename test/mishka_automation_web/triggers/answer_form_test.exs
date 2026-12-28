# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Triggers.AnswerFormTest do
  @moduledoc """
  The trigger form for an event that waits for an answer (`MishkaAutomation.Triggers.TriggerForm`):
  it asks how long the action waits and what happens without an answer, and nothing a background
  start has; a durable workflow reads there why it cannot, and its save is refused with the same
  words. The card says what it does. A site admin and a master do the same.
  """

  # serve_localhost!/1 caches the master site for the whole node; the taps are every test's.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Hooks.ResourceEvents
  alias MishkaAutomation.Test.{AnswerDesk, UnaskedPost}
  alias MishkaAutomationWeb.Triggers.Words

  @page "cms_core:page:before_create"
  @sentence "The check is not there right now."

  setup :serve_localhost!
  setup do: AnswerDesk.open!()

  defp memory_site(%{site: site}) do
    ctx = live_workflow(%{"type" => "manual"}, site: site)
    draft = "x" |> AnswerDesk.draft() |> Map.put("triggers", [%{"type" => "manual"}])
    AnswerDesk.site!(draft, ctx: ctx)
  end

  defp open(ctx, person) do
    {:ok, view, _html} =
      build_conn_for_host()
      |> log_in(person)
      |> live("/admin/dashboard/automation/workflows/#{ctx.workflow.id}?tab=triggers")

    view |> element("[data-testid=triggers-add]") |> render_click()
    view |> form() |> render_change(%{"form" => %{"kind" => "event"}})
    view |> form() |> render_change(%{"form" => %{"kind" => "event", "event" => @page}})
    view
  end

  defp form(view), do: view |> element("#trigger-window form")
  defp shows?(view, words), do: has_element?(view, "#trigger-window form", words)

  defp save(view, typed) do
    html =
      view
      |> form()
      |> render_submit(%{"form" => Map.merge(%{"kind" => "event", "event" => @page}, typed)})

    settled(view)
    html
  end

  defp added(ctx),
    do:
      ctx.workflow.id
      |> MishkaAutomation.list_triggers!(opts(ctx))
      |> Enum.reject(& &1.from_draft)

  test "asks a site admin and a master what an answer needs, and the card says it", ctx do
    ctx = memory_site(ctx)

    for person <- [ctx.admin, create_user_with_permissions!(["*"])] do
      view = open(ctx, person)

      for words <- [
            "Wait at most (ms)",
            "When no answer came in time",
            "The action waits for this workflow"
          ],
          do: assert(shows?(view, words), words)

      for words <- ["A change its own run makes", "What the person reads", "so it cannot"],
          do: refute(shows?(view, words), words)

      view
      |> form()
      |> render_change(%{
        "form" => %{"kind" => "event", "event" => @page, "fallback" => "refuse"}
      })

      assert shows?(view, "What the person reads")

      save(view, %{"timeout_ms" => "500", "fallback" => "refuse", "refusal" => @sentence})

      assert [%{settings: settings} = trigger] = added(ctx)

      assert %{"delivery" => "answer", "timeout_ms" => 500, "fallback" => "refuse"} = settings
      assert settings["refusal"] == @sentence

      assert unmarked(Words.detail(trigger)) =~
               "Answers the action that waits for it; with no answer in time it is refused."

      MishkaAutomation.remove_trigger!(trigger, opts(ctx))
      :sys.get_state(MishkaAutomation.Triggers.Taps)
    end
  end

  test "says nothing of a master's own while the action asks for both", ctx do
    ctx = memory_site(ctx)
    view = open(ctx, ctx.admin)

    for event <- [@page, "cms_core:user:before_create"] do
      view |> form() |> render_change(%{"form" => %{"kind" => "event", "event" => event}})
      assert shows?(view, "The action waits for this workflow")
      refute shows?(view, "Only a site admin's own is asked about")
    end
  end

  test "an action whose master's own does not ask is told apart" do
    assert [event] = ResourceEvents.asks(UnaskedPost)
    assert ResourceEvents.master_unasked?(UnaskedPost, event)
    refute ResourceEvents.master_unasked?(MishkaCmsCore.Runtime.Page, @page)
  end

  test "refuses a missing sentence and a wait longer than the site lets", ctx do
    ctx = memory_site(ctx)
    view = open(ctx, ctx.admin)

    save(view, %{"fallback" => "refuse", "refusal" => ""})
    assert shows?(view, "Write what the person reads when it is refused.")

    save(view, %{"timeout_ms" => "4000", "fallback" => "pass"})
    assert unmarked(render(view)) =~ "This site lets an action wait at most 2,000 ms"
    assert added(ctx) == []
  end

  test "tells a durable workflow why it cannot, and refuses to save it", ctx do
    ctx = live_workflow(%{"type" => "manual"}, site: ctx.site)
    view = open(ctx, ctx.admin)
    assert shows?(view, "This workflow is durable (it writes every step down")

    save(view, %{})
    assert unmarked(render(view)) =~ "switch this workflow to memory on its Settings tab"
    assert added(ctx) == []
  end

  test "an event that has happened asks for no answer", ctx do
    ctx = memory_site(ctx)
    view = open(ctx, ctx.admin)

    view
    |> form()
    |> render_change(%{"form" => %{"kind" => "event", "event" => "cms_core:page:after_create"}})

    assert shows?(view, "A change its own run makes")
    refute shows?(view, "Wait at most (ms)")
  end
end
