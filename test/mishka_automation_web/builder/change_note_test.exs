# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.ChangeNoteTest do
  @moduledoc """
  The icon in the "What changed" field of the publish window (`MishkaAutomationWeb.ChangeNoteWriter`): it is
  pale with its reason where no model can write, fills the field and nothing else, gives the person's own
  text back, never writes over what was typed meanwhile, and lets a person pick another model unless the site
  keeps to one. The model is the stand-in.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import ExUnit.CaptureLog
  import MishkaAutomation.Test.EditorSession, only: [written!: 1]
  import MishkaAutomation.Test.Spend, only: [budget!: 2, usage!: 2]
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Settings.NoteModel
  alias MishkaAutomation.Test.{AI, AIStandIn}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState

  @draft %{
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [
      %{
        "id" => "wait",
        "group" => "main",
        "type" => "delay",
        "name" => "Wait",
        "settings" => %{"seconds" => 1}
      }
    ]
  }

  @window "[data-testid=builder-publish-window]"
  @write "[data-testid=change-note-write]"
  @gear "[data-testid=change-note-gear]"
  @said "[data-testid=change-note-said]"
  @undo "[data-testid=change-note-undo]"
  @offer "[data-testid=change-note-offer]"
  @writer "[data-testid=change-note]"

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    opts = [actor: admin, tenant: site.id]
    project = create_project!(%{name: "Ops"}, opts)
    workflow = create_workflow!(%{name: "Walk", project_id: project.id, draft: @draft}, opts)

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{
      conn: log_in(build_conn_for_host(), admin),
      workflow: workflow,
      admin: admin,
      opts: opts,
      stand_in: AI.stand_in!()
    }
  end

  defp with_models(ctx),
    do: Map.put(ctx, :models, AI.provider!(ctx.stand_in, ctx.opts).models)

  defp window(ctx, conn \\ nil) do
    {:ok, view, _html} = live(conn || ctx.conn, Routes.builder_path(ctx.workflow.id))
    render_click(view, "stage_publish", %{})
    render_async(view)
    assert has_element?(view, @window)
    view
  end

  defp type(view, note),
    do: view |> form(@window <> " form", %{"form" => %{"note" => note}}) |> render_change()

  defp note(view) do
    view
    |> element(@window <> " textarea[name='form[note]']")
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
    |> String.trim()
  end

  defp press(view, at), do: view |> element(at) |> render_click()

  # Presses the icon with an answer that waits at the provider until `let_go/3`.
  defp press_held(ctx, view, text) do
    AI.expect_call(ctx.stand_in, {:hold, {:object, %{"note" => text}}})
    press(view, @write)
    assert_receive {:ai_stand_in_held, _port, held}
    held
  end

  # The browser sends what is still on its way from the keyboard, then asks for the text.
  defp let_go(view, held) do
    AIStandIn.release(held)
    wrapper = view |> render_async() |> wrapper()
    assert_asked_back(view, wrapper)
    view |> with_target("#" <> wrapper) |> render_hook("put", %{})
    assert_cursor_back(view, wrapper)
    render(view)
  end

  defp assert_asked_back(view, wrapper) do
    assert_push_event(view, "gervaz:exec-js", %{target: ^wrapper, js: js})
    assert [["focus", %{"to" => focus}], ["push", %{"event" => "put"}]] = JSON.decode!(js)
    assert focus =~ ":has(textarea:focus)"
  end

  # A field that gave its cursor away for the text to be drawn gets it back after.
  defp assert_cursor_back(view, wrapper) do
    assert_push_event(view, "gervaz:exec-js", %{target: ^wrapper, js: js})
    assert [["focus", %{"to" => focus}]] = JSON.decode!(js)
    assert focus == "##{wrapper}:has([data-role=change-note-said]:focus) textarea"
  end

  # The pieces of the bar up to the icon: a new one among them makes the browser move the button, which
  # takes the focus from it.
  defp before_icon(view) do
    [{_div, _attrs, pieces}] =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=change-note-bar]")
      |> LazyHTML.to_tree()

    pieces
    |> Enum.filter(&is_tuple/1)
    |> Enum.take_while(fn {tag, _attrs, _in} -> tag != "button" end)
    |> Enum.map(fn {tag, attrs, _in} -> {tag, List.keyfind(attrs, "id", 0)} end)
  end

  defp focus_of(view, at) do
    [press] =
      view
      |> element(at)
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.attribute("phx-click")

    assert [["focus", %{"to" => to}], ["push", _event]] = JSON.decode!(press)
    to
  end

  # The id of the writer on the page `html`, which the browser sends its `put` from.
  defp wrapper(html) do
    [id] =
      html |> LazyHTML.from_fragment() |> LazyHTML.query(@writer) |> LazyHTML.attribute("id")

    id
  end

  defp wrote!(ctx, view, text), do: let_go(view, press_held(ctx, view, text))

  defp title(view) do
    view |> element(@write) |> render() |> LazyHTML.from_fragment() |> attribute("title")
  end

  defp attribute(node, name), do: node |> LazyHTML.attribute(name) |> List.first() |> unmarked()

  test "with no model the icon is pale and says why, and who may set one is led there", ctx do
    view = window(ctx)
    why = "This site has no model for it. Set one in Settings first."
    assert has_element?(view, @write <> "[aria-disabled=true]")
    refute has_element?(view, @write <> "[disabled]")
    assert title(view) == why
    refute has_element?(view, @gear)
    models = Routes.settings_path("models")
    # The builder and Settings are of two live sessions, so the way there loads the page.
    way = "[href='#{models}']:not([data-phx-link])"
    assert has_element?(view, "[data-testid=change-note-set-up]" <> way)
    refute has_element?(view, @said, why)

    press(view, @write)
    assert has_element?(view, @said <> "[role=alert]", why)
    assert has_element?(view, @said <> " a" <> way, "Set a model in Settings")
    refute has_element?(view, @write <> "[aria-busy=true]")
    refute_received {:ai_stand_in, _port, _seen}
  end

  test "a publisher who may not change the settings gets the reason and no way there", ctx do
    publisher =
      create_user_with_permissions!(
        ["admin:dashboard:automation:workflow", "admin:dashboard:automation:workflow:write"],
        site_id: ctx.site.id
      )

    MishkaAutomation.add_member!(
      %{project_id: ctx.workflow.project_id, user_id: publisher.id, role: :publisher},
      ctx.opts
    )

    view = window(ctx, log_in(build_conn_for_host(), publisher))
    assert has_element?(view, @write <> "[aria-disabled=true]")
    refute has_element?(view, "[data-testid=change-note-set-up]")
  end

  test "with its budget spent it is pale with the budget's own sentence", ctx do
    with_models(ctx)
    budget!(ctx.site, actor: ctx.admin, cap: 1)
    usage!(ctx.site, cost: "2")
    view = window(ctx)
    assert has_element?(view, @write <> "[aria-disabled=true]")
    assert title(view) == "Held: the site's budget of the month is spent."
    refute has_element?(view, @gear)
  end

  test "it fills the field, publishes nothing, and Put mine back gives the person's text again",
       ctx do
    ctx = with_models(ctx)
    view = window(ctx)
    assert has_element?(view, @write <> "[aria-disabled=false]")
    type(view, "My own words")

    held = press_held(ctx, view, "Waits a second.")
    assert has_element?(view, @write <> "[aria-busy=true]")
    # A second press while it writes asks nobody.
    press(view, @write)
    let_go(view, held)

    assert note(view) == "Waits a second."
    assert has_element?(view, @write <> "[aria-busy=false]")
    assert has_element?(view, @said, "A model wrote it.")
    assert_received {:ai_stand_in, _port, _seen}
    refute_received {:ai_stand_in, _port, _seen}

    workflow = MishkaAutomation.get_workflow!(ctx.workflow.id, ctx.opts)
    assert is_nil(workflow.live_version_id)

    # Pressed again, the text to give back is still the person's, not the model's first.
    wrote!(ctx, view, "Waits one second, then ends.")
    assert note(view) == "Waits one second, then ends."
    press(view, @undo)
    assert note(view) == "My own words"
    refute has_element?(view, @undo)
  end

  test "once a person typed or kept their own, the old text has no way back", ctx do
    ctx = with_models(ctx)
    view = window(ctx)
    type(view, "My first words")
    wrote!(ctx, view, "Waits a second.")
    assert has_element?(view, @undo)
    type(view, "My second words")
    refute has_element?(view, @undo)

    held = press_held(ctx, view, "Waits one second.")
    type(view, "My second words, and more")
    AIStandIn.release(held)
    render_async(view)
    refute has_element?(view, @undo)
    press(view, "[data-testid=change-note-leave]")
    refute has_element?(view, @undo)
    assert note(view) == "My second words, and more"

    wrote!(ctx, view, "Waits a second, then ends.")
    press(view, @undo)
    assert note(view) == "My second words, and more"
  end

  test "the icon keeps the focus while a model writes and after, and both are said", ctx do
    ctx = with_models(ctx)
    view = window(ctx)
    busy = "[data-testid=change-note-busy][role=status]"
    bar = before_icon(view)
    assert has_element?(view, busy)
    refute has_element?(view, busy, "A model writes it")

    type(view, "Mine")
    held = press_held(ctx, view, "Waits a second.")
    assert before_icon(view) == bar
    assert has_element?(view, busy, "A model writes it")
    assert has_element?(view, @write <> "[aria-disabled=true][aria-busy=true]")
    refute has_element?(view, @write <> "[disabled]")

    let_go(view, held)
    assert before_icon(view) == bar
    refute has_element?(view, busy, "A model writes it")
    assert has_element?(view, @write <> "[aria-disabled=false]")
    assert has_element?(view, @said <> "[role=status]", "A model wrote it.")
    # The button that goes with its press hands the focus on.
    assert focus_of(view, @undo) =~ ~r/-write\z/
  end

  test "an empty field leaves nothing to put back", ctx do
    ctx = with_models(ctx)
    view = window(ctx)
    wrote!(ctx, view, "Waits a second.")
    assert note(view) == "Waits a second."
    refute has_element?(view, @undo)
  end

  test "what is typed while it writes stays, and the model's text is offered", ctx do
    ctx = with_models(ctx)
    view = window(ctx)
    held = press_held(ctx, view, "Waits a second.")
    # Each letter is sent at once now, so the answer finds the last one.
    assert has_element?(view, @window <> " textarea[phx-debounce='0']")
    type(view, "I type on")
    AIStandIn.release(held)
    render_async(view)

    assert note(view) == "I type on"
    assert has_element?(view, @offer, "Waits a second.")
    refute has_element?(view, @window <> " textarea[phx-debounce='0']")

    assert focus_of(view, "[data-testid=change-note-take]") =~ ~r/-write\z/
    assert focus_of(view, "[data-testid=change-note-leave]") =~ ~r/ textarea\z/
    press(view, "[data-testid=change-note-take]")
    assert note(view) == "Waits a second."
    refute has_element?(view, @offer)
    press(view, @undo)
    assert note(view) == "I type on"
  end

  test "a letter that comes with the answer stays too", ctx do
    ctx = with_models(ctx)
    view = window(ctx)
    held = press_held(ctx, view, "Waits a second.")
    AIStandIn.release(held)
    wrapper = view |> render_async() |> wrapper()
    assert_asked_back(view, wrapper)
    type(view, "L")
    view |> with_target("#" <> wrapper) |> render_hook("put", %{})
    assert note(view) == "L"
    assert_cursor_back(view, wrapper)
    assert has_element?(view, @offer, "Waits a second.")
    press(view, "[data-testid=change-note-leave]")
    refute has_element?(view, @offer)
    assert note(view) == "L"
  end

  test "a refusal is said under the field, which stays as it was", ctx do
    with_models(ctx)
    view = window(ctx)
    type(view, "Mine")
    for _model <- 1..2, do: AI.expect_call(ctx.stand_in, :refusal)
    press(view, @write)
    render_async(view)
    assert view |> element(@said) |> render() |> unmarked() =~ "refused to answer"
    assert note(view) == "Mine"
    assert has_element?(view, @write <> "[aria-busy=false]")
  end

  test "a window closed while it writes drops the answer and logs nothing", ctx do
    ctx = with_models(ctx)
    view = window(ctx)
    answered = MishkaAutomation.AI.Ask.events().answered
    watch_telemetry([answered])
    held = press_held(ctx, view, "Waits a second.")

    log =
      capture_log(fn ->
        render_click(view, "close_window", %{})
        refute has_element?(view, @window)
        AIStandIn.release(held)
        assert_receive {^answered, _ref, _duration, %{outcome: :ok, job: "what_changed"}}
        refute has_element?(view, @window)
      end)

    refute log =~ "error"
  end

  test "another model is picked for this window alone, the site's own marked", ctx do
    ctx = with_models(ctx)
    view = window(ctx)
    refute has_element?(view, "[data-testid=change-note-models]")
    press(view, @gear)
    render_async(view)
    models = "[data-testid=change-note-models]"

    assert view |> element(models <> " [role=option]", "stand-in-small") |> render() |> unmarked() =~
             "stand-in-small (default)"

    press(view, models <> " [role=option][phx-value-id='#{ctx.models["stand-in-large"].id}']")
    wrote!(ctx, view, "Waits a second.")
    assert %{body: %{"model" => "stand-in-large"}} = AI.assert_asked(ctx.stand_in)

    again = window(ctx)
    wrote!(ctx, again, "Waits a second.")
    assert %{body: %{"model" => "stand-in-small"}} = AI.assert_asked(ctx.stand_in)
  end

  test "a site that keeps to its model offers no other", ctx do
    with_models(ctx)
    {:ok, _kept} = NoteModel.put(ctx.admin, ctx.site.id, true)
    view = window(ctx)
    assert has_element?(view, @write <> "[aria-disabled=false]")
    refute has_element?(view, @gear)
  end

  test "a master with the site picked gets it from that site's model", ctx do
    ctx = with_models(ctx)
    master = create_admin("note-master@example.com")
    :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, ctx.site.id)
    view = window(ctx, log_in(build_conn_for_host(), master))
    wrote!(ctx, view, "Waits a second.")
    assert note(view) == "Waits a second."
  end

  test "opening the window asks no model", ctx do
    with_models(ctx)
    window(ctx)
    refute_received {:ai_stand_in, _port, _seen}
    :ok = written!(ctx.workflow)
  end
end
