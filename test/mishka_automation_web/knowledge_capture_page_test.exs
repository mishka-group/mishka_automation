# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.KnowledgeCapturePageTest do
  @moduledoc """
  Capture on the Knowledge page (#237): a link, a text or a chat message saved from the section,
  its six steps lit as the job reaches them, the question where it belongs and the toast of each
  answer, the window when a press alone does not say which memory, and Captured today.
  """
  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.Knowledge,
    only: [
      capture!: 3,
      decide_share: 4,
      index!: 1,
      on_provider!: 2,
      reader: 2,
      recording: 1,
      run_captures!: 0,
      serve_page: 1,
      serve_page: 2,
      share_request: 1,
      voice_model!: 2
    ]

  require Ash.Query

  alias MishkaAutomation.Knowledge.Capture
  alias MishkaAutomation.Knowledge.Page.CaptureForm
  alias MishkaAutomation.Knowledge.Parser.Pdf
  alias MishkaAutomation.{KnowledgeCapture, KnowledgeNote}
  alias MishkaAutomation.Test.Leaving
  alias MishkaCmsCore.Runtime.Media

  @page """
  <html><head><title>Your app already has an MCP server</title></head>
  <body><nav>Home · Blog</nav><main><h1>Your app already has an MCP server</h1>
  <p>Ash resources describe their actions, so an MCP server can list them as tools.</p></main>
  <footer>© Ash</footer></body></html>
  """
  @url "https://ash-hq.org/blog/your-app-already-has-an-mcp-server"
  @note_form "[id^=knowledge-note-form] form"

  defp steps(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=knowledge-capture-step]")
    |> Enum.map(
      &{hd(LazyHTML.attribute(&1, "data-key")), hd(LazyHTML.attribute(&1, "data-state"))}
    )
  end

  defp mine(ctx, actor) do
    KnowledgeCapture
    |> Ash.Query.filter(by_id == ^actor.id)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  defp save(view, params) do
    view
    |> form("[id^=knowledge-capture-form] form")
    |> render_submit(%{"form" => params})
  end

  test "a typed capture is not left without asking, and nothing is asked once it is kept", ctx do
    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)
    render_async(view)
    refute Leaving.armed?(view)

    view
    |> form("[id^=knowledge-capture-form] form")
    |> render_change(%{"form" => %{"url" => @url}})

    Leaving.leave(view, "/admin/dashboard/automation")
    assert Leaving.asks?(view)
    render_click(view, "question_cancel", %{})
    assert Leaving.armed?(view)

    save(view, %{"url" => @url})
    refute Leaving.armed?(view)
  end

  test "a new file may be a recording the media library takes", ctx do
    {:ok, view, _html} = open_knowledge(ctx.master_conn)
    render_async(view)

    view
    |> form("[id^=knowledge-capture-form] form")
    |> render_change(%{"form" => %{"source" => "file"}})

    says = unmarked(render(view))
    assert says =~ CaptureForm.upload_text()

    assert CaptureForm.upload_text() =~ "mp3, m4a, wav, ogg"
    assert Enum.all?([".mp3", ".wav", "audio/*", ".mp4"], &(&1 in CaptureForm.uploads()))
    assert Media.extensions().audio == [".mp3", ".m4a", ".wav", ".ogg"]
  end

  test "a master and a site admin capture a link: six steps, then where it belongs", ctx do
    serve_page(@page)

    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      {:ok, view, _html} = open_knowledge(conn)
      render_async(view)
      assert has_element?(view, "[data-testid='knowledge-section-automation.knowledge.capture']")
      assert Enum.all?(steps(view), &(elem(&1, 1) == "waiting"))

      save(view, %{"source" => "link", "url" => @url})

      assert has_element?(
               view,
               "[data-testid=knowledge-capture-save][data-busy=true]",
               "Capturing…"
             )

      view |> element("[data-testid=knowledge-capture-save]") |> render_click()
      assert unmarked(render(view)) =~ "It is being captured. One moment."

      run_captures!()
      render_async(view)

      assert [
               {"fetch", "done"},
               {"clean", "done"},
               {"summarize", "done"},
               {"tag", "done"},
               {"embed", _words},
               {"place", "running"}
             ] = steps(view)

      assert unmarked(render(view)) =~
               "Where does &quot;Your app already has an MCP server&quot; belong?"

      view
      |> element("[data-testid=knowledge-capture-place][data-place=personal]")
      |> render_click()

      assert unmarked(render(view)) =~
               "&quot;Your app already has an MCP server&quot; is kept for you alone."

      refute has_element?(view, "[data-testid=knowledge-capture-ask]")
      assert has_element?(view, "[data-testid=knowledge-capture-save][data-busy=false]")
      assert has_element?(view, "[data-testid=knowledge-captured-row]", "Saved")
    end
  end

  test "a page that looks like a kept note says so, and Replace puts its text there", ctx do
    page = fn last ->
      rules = for n <- 1..12, into: "", do: "<p>Rule #{n} of the returns desk names a shelf.</p>"
      "<!DOCTYPE html><h1>Returns</h1>" <> rules <> "<p>#{last}</p>"
    end

    serve_page(page.("Refunds take 14 days."))
    first = capture!("link", %{url: "https://docs.example.com/v1/returns"}, ctx.site_admin)
    {:ok, %{note_id: id}} = Capture.place(first, :personal, ctx.site_admin)
    index!(ctx.site)
    serve_page(page.("Refunds take 30 days."))
    capture!("link", %{url: "https://docs.example.com/v2/returns"}, ctx.site_admin)

    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)
    render_async(view)
    assert has_element?(view, "[data-testid=knowledge-capture-alike] a[href$='#{id}']", "Returns")
    assert unmarked(render(view)) =~ "% the same. Pick a place below to keep both."

    view |> element("[data-testid=knowledge-capture-replace]") |> render_click()

    assert unmarked(render(view)) =~
             "The note has the new text. The one before is in its versions."

    refute has_element?(view, "[data-testid=knowledge-capture-ask]")
    render_async(view)
  end

  test "with no model and no embedder the question says so, for a plain text and a private one",
       ctx do
    for {conn, text} <- [
          {ctx.master_conn, "Refunds take 14 days."},
          {ctx.site_admin_conn, "Write to ada@example.com about the refund."}
        ] do
      {:ok, view, _html} = open_knowledge(conn)
      render_async(view)
      save(view, %{"source" => "text", "text" => text})
      run_captures!()
      render_async(view)

      told = view |> element("[data-testid=knowledge-capture-told]") |> render() |> unmarked()
      assert told =~ "First lines kept, no model is set. Found by its words, no embedder is set."
      refute unmarked(render(view)) =~ "It was summarized, tagged and embedded."
    end
  end

  test "a text that looks private: Only me ends the wait, a project asks a person unless they may share",
       ctx do
    project = create_project!([name: "Content"], actor: ctx.site_admin, tenant: ctx.site.id)
    {:ok, _made} = MishkaAutomation.Knowledge.ensure_memories(ctx.site.id)

    member =
      reader(ctx.site,
        permissions: [
          "admin:dashboard:automation:knowledge",
          "admin:dashboard:automation:knowledge:write"
        ],
        project: project,
        role: :editor
      )

    member_conn = log_in(build_conn_for_host(), member)
    own = "Pick Only me and your own searches find it"
    shares = "until you pick how far it reaches"

    for {conn, actor, place, state, says, tells} <- [
          {ctx.master_conn, ctx.master, "personal", :fresh, shares, "is kept for you alone."},
          {ctx.site_admin_conn, ctx.site_admin, "project", :fresh, shares,
           "was saved to the project."},
          {member_conn, member, "personal", :fresh, own, "is kept for you alone."},
          {member_conn, member, "project", :needs_approval, own,
           "It looks private, so it waits for a person before search finds it."}
        ] do
      {:ok, view, _html} = open_knowledge(conn)
      render_async(view)
      save(view, %{"source" => "text", "text" => "Call the desk on +971 4 123 4567."})
      run_captures!()
      render_async(view)

      assert view |> element("[data-testid=knowledge-capture-ask]") |> render() |> unmarked() =~
               says

      view
      |> element("[data-testid=knowledge-capture-place][data-place=#{place}]")
      |> render_click()

      assert unmarked(render(view)) =~ tells
      %{note_id: id} = ctx |> mine(actor) |> Enum.max_by(& &1.inserted_at, DateTime)
      note = Ash.get!(KnowledgeNote, id, tenant: ctx.site.id, authorize?: false)
      assert note.state == state
      assert is_map(share_request(note)) == (state == :needs_approval)
    end
  end

  test "Enter while a capture asks starts nothing; the waiting one is still placed", ctx do
    for {conn, actor} <- [{ctx.master_conn, ctx.master}, {ctx.site_admin_conn, ctx.site_admin}] do
      {:ok, view, _html} = open_knowledge(conn)
      render_async(view)

      save(view, %{"source" => "text", "text" => "Refunds take 14 days."})
      run_captures!()
      render_async(view)
      assert has_element?(view, "[data-testid=knowledge-capture-ask]")

      save(view, %{"source" => "text", "text" => "Another note to keep."})

      assert has_element?(view, "[data-toast-id]", "Pick where it belongs first.")
      assert has_element?(view, "textarea[name='form[text]']", "Another note to keep.")
      assert has_element?(view, "[data-testid=knowledge-capture-ask]")
      assert [%{state: :asking}] = mine(ctx, actor)

      view
      |> element("[data-testid=knowledge-capture-place][data-place=personal]")
      |> render_click()

      assert [%{state: :saved}] = mine(ctx, actor)
      refute has_element?(view, "[data-testid=knowledge-capture-ask]")
    end
  end

  test "a capture asking that the page did not show is read next once one is placed", ctx do
    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)
    render_async(view)

    save(view, %{"source" => "text", "text" => "Refunds take 14 days."})
    run_captures!()
    render_async(view)

    assert {:ok, _bot} =
             MishkaAutomation.Knowledge.Capture.start(
               "chat_message",
               %{text: "Ship on Fridays."},
               ctx.site_admin
             )

    run_captures!()
    render_async(view)
    assert [_shown, _hidden] = Enum.filter(mine(ctx, ctx.site_admin), &(&1.state == :asking))

    for _capture <- 1..2 do
      view
      |> element("[data-testid=knowledge-capture-place][data-place=personal]")
      |> render_click()

      render_async(view)
    end

    assert Enum.all?(mine(ctx, ctx.site_admin), &(&1.state == :saved))
    refute has_element?(view, "[data-testid=knowledge-capture-ask]")
  end

  test "after a Save the card stays on the kind picked, its box emptied", ctx do
    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)
    render_async(view)
    assert has_element?(view, "input[name='form[source]'][value=link][checked]")

    for {source, field, text} <- [
          {"text", "text", "Refunds take 14 days."},
          {"chat_message", "message", "Ship on Fridays."}
        ] do
      save(view, %{"source" => source, field => text})
      run_captures!()
      render_async(view)

      assert has_element?(view, "input[name='form[source]'][value=#{source}][checked]")
      assert has_element?(view, "textarea[name='form[#{field}]']")
      refute has_element?(view, "textarea[name='form[#{field}]']", text)

      view
      |> element("[data-testid=knowledge-capture-place][data-place=personal]")
      |> render_click()

      assert has_element?(view, "input[name='form[source]'][value=#{source}][checked]")
      refute has_element?(view, "input[name='form[url]']")
    end
  end

  test "a check of the source answers under its box, and a refused link says why", ctx do
    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)
    render_async(view)

    save(view, %{"source" => "link", "url" => "ash-hq.org"})
    assert unmarked(render(view)) =~ "A link starts with https:// and names a site."

    save(view, %{"source" => "link", "url" => "https://elixir-lang.org/my blog/"})
    assert unmarked(render(view)) =~ "A link cannot have spaces in it."

    save(view, %{"source" => "text", "text" => "  "})
    assert unmarked(render(view)) =~ "There is nothing to save yet."

    save(view, %{"source" => "link", "url" => "https://inside.example.com/wiki"})
    assert unmarked(render(view)) =~ "The address points inside a private network."

    refute has_element?(view, "[data-testid=knowledge-captured-row]")
    refute KnowledgeCapture |> Ash.read!(tenant: ctx.site.id, authorize?: false) |> Enum.any?()
    refute KnowledgeNote |> Ash.read!(tenant: ctx.site.id, authorize?: false) |> Enum.any?()
  end

  test "a new Save clears the last failure, and a failed capture is named by its address", ctx do
    feed =
      ~s(<?xml version="1.0"?><rss version="2.0"><channel><title>Blog</title><item><guid>1</guid><title>Hello</title></item></channel></rss>)

    serve_page(feed, "application/rss+xml")
    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)
    render_async(view)

    save(view, %{"source" => "link", "url" => "https://ash-hq.org/feed"})
    run_captures!()
    render_async(view)

    assert has_element?(view, "[data-testid=knowledge-capture-error]", "This address is a feed.")
    assert has_element?(view, "[data-testid=knowledge-captured-row]", "ash-hq.org/feed")

    assert has_element?(
             view,
             "[data-testid=knowledge-captured-row][data-pill='Could not be captured']",
             "This address is a feed."
           )

    refute has_element?(view, "[data-testid=knowledge-captured-row]", "Capturing…")

    save(view, %{"source" => "link", "url" => "http://elixir-lang.org/blog/"})
    assert unmarked(render(view)) =~ "A link starts with https:// and names a site."
    refute has_element?(view, "[data-testid=knowledge-capture-error]")
  end

  test "a page over the size leads who may change it to the setting, and others to them", ctx do
    serve_page(
      "<!DOCTYPE html><title>Long</title><p>" <> String.duplicate("They take 14 days. ", 80_000)
    )

    for {conn, there, not_there} <- [
          {ctx.master_conn, "knowledge-page-size", "knowledge-page-size-ask"},
          {ctx.site_admin_conn, "knowledge-page-size-ask", "knowledge-page-size"}
        ] do
      {:ok, view, _html} = open_knowledge(conn)
      render_async(view)
      save(view, %{"source" => "link", "url" => @url})
      run_captures!()
      render_async(view)

      error = "[data-testid=knowledge-capture-error]"
      assert view |> element(error) |> render() |> unmarked() =~ "at most 1 MB is read"
      assert has_element?(view, "#{error} [data-testid=#{there}]")
      refute has_element?(view, "#{error} [data-testid=#{not_there}]")
    end
  end

  test "a failed capture leaves the list with Remove, only for the person whose it is", ctx do
    serve_page("nothing", "application/zip")

    for {conn, person} <- [{ctx.site_admin_conn, ctx.site_admin}, {ctx.master_conn, ctx.master}] do
      {:ok, view, _html} = open_knowledge(conn)
      render_async(view)
      save(view, %{"source" => "link", "url" => "https://ash-hq.org/files"})
      run_captures!()
      render_async(view)
      row = "[data-testid=knowledge-captured-row][data-state=failed]"
      assert has_element?(view, row)
      [%{id: id}] = mine(ctx, person)

      other = if person.id == ctx.master.id, do: ctx.site_admin, else: ctx.master
      assert Capture.dismiss(id, other, ctx.site.id) == :ok
      assert [%{id: ^id}] = mine(ctx, person)

      view |> element("[data-testid=knowledge-captured-remove]") |> render_click()
      render_async(view)
      refute has_element?(view, row)
      assert mine(ctx, person) == []
    end
  end

  test "a kept capture has no Remove", ctx do
    serve_page(@page)
    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)
    render_async(view)
    save(view, %{"source" => "link", "url" => @url})
    run_captures!()
    render_async(view)
    assert has_element?(view, "[data-testid=knowledge-captured-row]")
    refute has_element?(view, "[data-testid=knowledge-captured-remove]")
    [%{id: id}] = mine(ctx, ctx.site_admin)
    render_click(view, "knowledge_capture_remove", %{"id" => id})
    assert [%{id: ^id}] = mine(ctx, ctx.site_admin)
    assert render(view) =~ "Only a capture that failed or was cancelled can be removed."
  end

  test "a pasted text placed in the project, and the whole site asks a person", ctx do
    project = create_project!([name: "Content"], actor: ctx.site_admin, tenant: ctx.site.id)

    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)
    render_async(view)

    save(view, %{"source" => "text", "text" => "Refunds above $100 need a person."})
    run_captures!()
    render_async(view)
    assert {"fetch", "done"} = hd(steps(view))
    assert has_element?(view, "[data-testid=knowledge-capture-step]", "Read")

    view
    |> element("[data-testid=knowledge-capture-place][data-place=project]")
    |> render_click()

    assert unmarked(render(view)) =~ "was saved to the project."

    note = KnowledgeNote |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
    assert note.scope == :project

    assert MishkaAutomation.KnowledgeMemory
           |> Ash.get!(note.memory_id, tenant: ctx.site.id, authorize?: false)
           |> Map.get(:project_id) == project.id

    save(view, %{"source" => "chat_message", "message" => "Ship on Fridays, never on Mondays."})
    run_captures!()
    render_async(view)

    view
    |> element("[data-testid=knowledge-capture-place][data-place=site]")
    |> render_click()

    assert unmarked(render(view)) =~ "It asks to be shared with everyone on this site."

    assert has_element?(
             view,
             "[data-testid=knowledge-captured-row]",
             "Asks: share with the site?"
           )

    request =
      MishkaAutomation.KnowledgeShareRequest
      |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)

    assert {:ok, %{state: :kept_narrow}} =
             decide_share(request, "rejected", ctx.master, note: "Only this team needs it")

    render_async(view)

    refute has_element?(
             view,
             "[data-testid=knowledge-captured-row]",
             "Asks: share with the site?"
           )

    assert has_element?(view, "[data-testid=knowledge-captured-row]", "Kept for you alone")
  end

  test "a capture shared with the whole site says so in Captured today once approved", ctx do
    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)
    render_async(view)

    save(view, %{"source" => "text", "text" => "The office is closed on public holidays."})
    run_captures!()
    render_async(view)

    view
    |> element("[data-testid=knowledge-capture-place][data-place=site]")
    |> render_click()

    request =
      MishkaAutomation.KnowledgeShareRequest
      |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)

    assert {:ok, %{state: :approved}} = decide_share(request, "approved", ctx.master, to: "site")

    render_async(view)
    assert unmarked(render(view)) =~ "Shared with everyone on this site"
  end

  test "Captured today says Archived once its note is, and Saved again when it is back", ctx do
    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)
    render_async(view)

    save(view, %{"source" => "text", "text" => "The office is closed on public holidays."})
    run_captures!()
    render_async(view)

    view
    |> element("[data-testid=knowledge-capture-place][data-place=personal]")
    |> render_click()

    render_async(view)
    pill = &has_element?(view, "[data-testid=knowledge-captured-row][data-pill=#{&1}]")
    assert pill.("Saved")

    opts = [tenant: ctx.site.id, authorize?: false]
    [note] = Ash.read!(MishkaAutomation.KnowledgeNote, opts)
    :ok = Ash.destroy!(note, [action: :archive] ++ opts)
    render_async(view)
    assert pill.("Archived")

    MishkaAutomation.KnowledgeNote
    |> Ash.Query.for_read(:with_archived, %{id: note.id}, opts)
    |> Ash.read_one!()
    |> Ash.update!(%{}, [action: :bring_back] ++ opts)

    render_async(view)
    assert pill.("Saved")
  end

  test "This workflow asks which workflow in a window, then places it there", ctx do
    project = create_project!([name: "Content"], actor: ctx.site_admin, tenant: ctx.site.id)

    workflow =
      create_workflow!([project_id: project.id, name: "Publish a post"],
        actor: ctx.master,
        tenant: ctx.site.id
      )

    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)
    render_async(view)
    save(view, %{"source" => "text", "text" => "Every post cites the changelog."})
    run_captures!()
    render_async(view)

    view
    |> element("[data-testid=knowledge-capture-place][data-place=workflow]")
    |> render_click()

    assert has_element?(view, "[id^=knowledge-capture-place-form] form")

    picked = %{"memory_id" => project_memory_id(ctx, project)}

    view
    |> form("[id^=knowledge-capture-place-form] form")
    |> render_change(%{"form" => picked})

    Leaving.assert_close_asks(view, "knowledge-capture-place-window")

    view
    |> form("[id^=knowledge-capture-place-form] form")
    |> render_submit(%{
      "form" => %{"memory_id" => project_memory_id(ctx, project), "workflow_id" => workflow.id}
    })

    assert unmarked(render(view)) =~ "was saved to this workflow."
    capture = KnowledgeCapture |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
    assert capture.state == :saved and capture.place == :workflow

    note = Ash.get!(KnowledgeNote, capture.note_id, tenant: ctx.site.id, authorize?: false)
    assert note.scope == :workflow and note.workflow_id == workflow.id
  end

  defp toasts(view, text),
    do:
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-role=gervaz-toast]")
      |> Enum.count(&(&1 |> LazyHTML.text() |> unmarked() |> String.contains?(text)))

  defp asking!(ctx, text) do
    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)
    render_async(view)
    save(view, %{"source" => "text", "text" => text})
    run_captures!()
    render_async(view)
    assert has_element?(view, "[data-testid=knowledge-capture-ask]")
    {view, Ash.read_one!(KnowledgeCapture, tenant: ctx.site.id, authorize?: false)}
  end

  test "Only me pressed again on a page still showing the question answers once", ctx do
    {view, capture} = asking!(ctx, "Pressed twice.")
    press = "[data-testid=knowledge-capture-place][data-place=personal]"
    view |> element(press) |> render_click()

    send(view.pid, %Phoenix.Socket.Broadcast{
      topic: "automation:knowledge_capture:#{ctx.site.id}:changed",
      event: "update",
      payload: %{data: capture}
    })

    view |> element(press) |> render_click()

    assert toasts(view, "is kept for you alone.") == 1
    refute has_element?(view, "[data-testid=knowledge-capture-ask]")

    assert %{state: :saved, place: :personal} =
             Ash.get!(KnowledgeCapture, capture.id, tenant: ctx.site.id, authorize?: false)
  end

  test "Cancel at where it belongs keeps nothing: the capture ends and its note is archived",
       ctx do
    {view, capture} = asking!(ctx, "Not worth keeping.")

    view |> element("[data-testid=knowledge-capture-cancel]") |> render_click()

    assert toasts(view, "was not kept.") == 1
    refute has_element?(view, "[data-testid=knowledge-capture-ask]")
    assert has_element?(view, "[data-testid=knowledge-capture-save][data-busy=false]")
    assert has_element?(view, "[data-testid=knowledge-captured-row]", "Cancelled")

    assert %{state: :cancelled, input: nil} =
             Ash.get!(KnowledgeCapture, capture.id, tenant: ctx.site.id, authorize?: false)

    assert {:ok, %{state: :archived}} =
             KnowledgeNote
             |> Ash.Query.for_read(:with_archived, %{id: capture.note_id})
             |> Ash.read_one(tenant: ctx.site.id, authorize?: false)
  end

  test "a capture under way is shown again after a reload", ctx do
    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)
    render_async(view)
    save(view, %{"source" => "text", "text" => "A note that waits."})
    run_captures!()

    {:ok, again, _html} = open_knowledge(ctx.site_admin_conn)
    render_async(again)
    assert has_element?(again, "[data-testid=knowledge-capture-ask]", "A note that waits")
  end

  test "a reader who may not write sees no Capture", ctx do
    reader =
      create_user_with_permissions!(
        MishkaAutomation.Test.KnowledgePageCase.admin_permissions() --
          ["admin:dashboard:automation:knowledge:write"],
        site_id: ctx.site.id
      )

    {:ok, view, _html} = open_knowledge(log_in(build_conn_for_host(), reader))
    refute has_element?(view, "[data-testid=knowledge-capture]")
    assert has_element?(view, "[data-testid=knowledge-find]")
  end

  test "Add a note keeps a link: its page is fetched once when it is saved", ctx do
    serve_page(@page)
    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)

    view
    |> element("[data-testid='knowledge-head-automation.knowledge.add_note']")
    |> render_click()

    view
    |> form("[id^=knowledge-note-form] form")
    |> render_change(%{"form" => %{"kind" => "web_page"}})

    assert has_element?(view, "[id^=knowledge-note-form] input[name='form[link]']")
    refute has_element?(view, "[id^=knowledge-note-form] textarea[name='form[text]']")

    view
    |> form("[id^=knowledge-note-form] form")
    |> render_submit(%{
      "form" => %{
        "kind" => "web_page",
        "title" => "MCP for Ash",
        "link" => @url,
        "memory_id" => ctx.memory.id
      }
    })

    assert unmarked(render(view)) =~ "&quot;MCP for Ash&quot; was saved."
    note = KnowledgeNote |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
    assert note.kind == :web_page and note.source =~ "ash-hq.org/blog"
  end

  test "a link kept already says where, opens it, or keeps another copy", ctx do
    serve_page(@page)
    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)
    render_async(view)

    save(view, %{"source" => "link", "url" => @url})
    run_captures!()
    render_async(view)

    view
    |> element("[data-testid=knowledge-capture-place][data-place=personal]")
    |> render_click()

    [note] = KnowledgeNote |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    captures = KnowledgeCapture |> Ash.read!(tenant: ctx.site.id, authorize?: false) |> length()

    save(view, %{"source" => "link", "url" => @url <> "/"})

    assert has_element?(
             view,
             "[data-testid=knowledge-capture-kept]",
             "Your app already has an MCP server"
           )

    assert has_element?(
             view,
             ~s([data-testid=knowledge-capture-kept-open][href$="/knowledge/notes/#{note.id}"])
           )

    assert captures ==
             KnowledgeCapture |> Ash.read!(tenant: ctx.site.id, authorize?: false) |> length()

    view |> element("[data-testid=knowledge-capture-again]") |> render_click()
    refute has_element?(view, "[data-testid=knowledge-capture-kept]")
    assert has_element?(view, "[data-testid=knowledge-capture-save][data-busy=true]")

    run_captures!()
    render_async(view)

    view
    |> element("[data-testid=knowledge-capture-place][data-place=personal]")
    |> render_click()

    assert 2 == KnowledgeNote |> Ash.read!(tenant: ctx.site.id, authorize?: false) |> length()
  end

  test "Add a note tells a link its memory keeps already, and Keep another copy saves it again",
       ctx do
    serve_page(@page)
    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)

    add = fn extra ->
      view
      |> element("[data-testid='knowledge-head-automation.knowledge.add_note']")
      |> render_click()

      view
      |> form("[id^=knowledge-note-form] form")
      |> render_change(%{"form" => %{"kind" => "web_page"}})

      view
      |> form("[id^=knowledge-note-form] form")
      |> render_submit(%{
        "form" =>
          Map.merge(
            %{
              "kind" => "web_page",
              "title" => "MCP for Ash",
              "link" => @url,
              "memory_id" => ctx.memory.id
            },
            extra
          )
      })

      unmarked(render(view))
    end

    assert add.(%{}) =~ "&quot;MCP for Ash&quot; was saved."
    assert add.(%{}) =~ "This memory keeps this link already, as &quot;MCP for Ash&quot;."
    assert 1 == KnowledgeNote |> Ash.read!(tenant: ctx.site.id, authorize?: false) |> length()

    view
    |> form("[id^=knowledge-note-form] form")
    |> render_submit(%{
      "form" => %{
        "kind" => "web_page",
        "title" => "MCP for Ash",
        "link" => @url,
        "memory_id" => ctx.memory.id,
        "again" => "true"
      }
    })

    assert 2 == KnowledgeNote |> Ash.read!(tenant: ctx.site.id, authorize?: false) |> length()
  end

  test "Capture → File uploads a new file into the site's media library, then keeps it", ctx do
    {:ok, plain, _html} = open_knowledge(ctx.site_admin_conn)
    render_async(plain)
    pick_file(plain)
    refute has_element?(plain, "[id^=knowledge-capture-form] input[type=file]")

    media_admin =
      create_user_with_permissions!(
        MishkaAutomation.Test.KnowledgePageCase.admin_permissions() ++
          ["admin:dashboard:runtime:media"],
        site_id: ctx.site.id
      )

    media_conn = log_in(build_conn_for_host(), media_admin)
    {:ok, view, _html} = open_knowledge(media_conn)
    render_async(view)
    pick_file(view)

    form = "#knowledge-capture-form-0-form"
    upload = :upload_knowledge_capture_form_0

    refused =
      file_input(view, form, upload, [%{name: "photo.png", content: "PNG", type: "image/png"}])

    assert {:error, [[_ref, :not_accepted]]} = render_upload(refused, "photo.png")

    file =
      file_input(view, form, upload, [
        %{
          name: "refunds.md",
          content: "# Refunds\n\nRefunds above $100 need a person to approve them.",
          type: "text/markdown"
        }
      ])

    render_upload(file, "refunds.md")
    save(view, %{"source" => "file"})
    run_captures!()
    render_async(view)

    view
    |> element("[data-testid=knowledge-capture-place][data-place=personal]")
    |> render_click()

    assert [media] =
             MishkaCmsCore.Runtime.Media |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    assert media.format == "md" and media.name =~ "refunds"

    assert [note] = KnowledgeNote |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    assert note.kind == :file

    assert note.title =~ "refunds"

    {:ok, view, _html} = open_knowledge(media_conn)
    render_async(view)
    pick_file(view)

    again =
      file_input(view, form, upload, [
        %{name: "refunds.md", content: "# Refunds\n\nA second copy.", type: "text/markdown"}
      ])

    render_upload(again, "refunds.md")
    save(view, %{"source" => "file"})

    assert view |> render() |> LazyHTML.from_fragment() |> LazyHTML.text() |> unmarked() =~
             ~s(A file named "refunds" is in the media library already. Pick it above, or rename the file.)

    assert [_one] =
             MishkaCmsCore.Runtime.Media |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    # The library's names leave the ending out: a file of another kind goes in under a free one.
    table =
      file_input(view, form, upload, [
        %{name: "refunds.csv", content: "order,sum\n12,40\n", type: "text/csv"}
      ])

    render_upload(table, "refunds.csv")
    save(view, %{"source" => "file"})
    run_captures!()

    assert ["refunds", "refunds-csv"] =
             MishkaCmsCore.Runtime.Media
             |> Ash.read!(tenant: ctx.site.id, authorize?: false)
             |> Enum.map(& &1.name)
             |> Enum.sort()
  end

  test "a recording no model writes out is refused before the media library stores it", ctx do
    media_admin =
      create_user_with_permissions!(
        MishkaAutomation.Test.KnowledgePageCase.admin_permissions() ++
          ["admin:dashboard:runtime:media"],
        site_id: ctx.site.id
      )

    media_conn = log_in(build_conn_for_host(), media_admin)

    for conn <- [media_conn, ctx.master_conn] do
      says = kept_file(conn, "monday.mp4", "video/mp4", recording(1))
      assert says =~ "Set a model for voice notes in Settings, Knowledge, to keep a recording."
    end

    voice_model!(ctx.site, %{slug: "left"})
    says = kept_file(media_conn, "monday.mp4", "video/mp4", recording(1))
    assert says =~ ~s(This site has no model provider &quot;left&quot; now.)

    assert MishkaCmsCore.Runtime.Media |> Ash.read!(tenant: ctx.site.id, authorize?: false) == []
    assert Ash.read!(KnowledgeCapture, tenant: ctx.site.id, authorize?: false) == []
  end

  test "a file the library refuses says why, with the file's own values, for a site admin and a master",
       ctx do
    media_admin =
      create_user_with_permissions!(
        MishkaAutomation.Test.KnowledgePageCase.admin_permissions() ++
          ["admin:dashboard:runtime:media"],
        site_id: ctx.site.id
      )

    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)
    provider = on_provider!(ctx.site, actor: admin, kind: "openai", keys: ["sk-test-voices"])
    voice_model!(ctx.site, provider)

    for conn <- [log_in(build_conn_for_host(), media_admin), ctx.master_conn] do
      says = kept_file(conn, "talk.mp4", "video/mp4", "Only a text, not a film.")
      assert says =~ "The content of this file is not a .mp4 file."
      refute says =~ "%{"
    end

    assert MishkaCmsCore.Runtime.Media |> Ash.read!(tenant: ctx.site.id, authorize?: false) == []
  end

  test "a file that Save refused is let go with its reason, so leaving asks nothing", ctx do
    media_admin =
      create_user_with_permissions!(
        MishkaAutomation.Test.KnowledgePageCase.admin_permissions() ++
          ["admin:dashboard:runtime:media"],
        site_id: ctx.site.id
      )

    armed = "#admin-leave-guard[data-armed=true]"
    form = "#knowledge-capture-form-0-form"
    sentence = "There is no text to keep in it."

    for {conn, next} <- [
          {log_in(build_conn_for_host(), media_admin), "first.md"},
          {ctx.master_conn, "second.md"}
        ] do
      {:ok, view, _html} = open_knowledge(conn)
      render_async(view)
      pick_file(view)

      # A browser sends the form's change with the file.
      upload!(view, "blank.md", "text/markdown", " \n ")
      pick_file(view)
      assert has_element?(view, armed)

      save(view, %{"source" => "file"})
      assert has_element?(view, form, sentence)
      refute has_element?(view, armed)

      # The next file is a change again, and it can be kept.
      upload!(view, next, "text/markdown", "# Kept\n\nA text.")
      pick_file(view)
      html = view |> element(form) |> render()
      assert html =~ next
      refute html =~ "blank.md"
      assert has_element?(view, armed)
      save(view, %{"source" => "file"})
      run_captures!()
      render_async(view)
      assert has_element?(view, "[data-testid=knowledge-capture-place]")
    end
  end

  test "a file that cannot be read is refused before the media library stores it", ctx do
    media_admin =
      create_user_with_permissions!(
        MishkaAutomation.Test.KnowledgePageCase.admin_permissions() ++
          ["admin:dashboard:runtime:media"],
        site_id: ctx.site.id
      )

    media_conn = log_in(build_conn_for_host(), media_admin)
    not_utf8 = "Caf" <> <<0xE9>> <> " opens at nine."

    for {name, type, content, sentence} <- [
          {"scan.pdf", "application/pdf", " \n\f ",
           "The PDF has no text to read. It may hold only pictures of pages."},
          {"cafe.txt", "text/plain", not_utf8, "The text is not UTF-8, so it cannot be read."},
          {"cafe.csv", "text/csv", not_utf8, "The file is not UTF-8, so it cannot be read."},
          {"blank.md", "text/markdown", " \n ", "There is no text to keep in it."}
        ],
        conn <- [media_conn, ctx.master_conn] do
      assert kept_file(conn, name, type, content) =~ sentence
    end

    pdf_reader!("pdftotext_broken")

    assert kept_file(media_conn, "torn.pdf", "application/pdf", "%PDF-1.7 torn") =~
             "The PDF could not be read."

    assert MishkaCmsCore.Runtime.Media |> Ash.read!(tenant: ctx.site.id, authorize?: false) == []
    assert Ash.read!(KnowledgeCapture, tenant: ctx.site.id, authorize?: false) == []
  end

  test "the upload says in words what a file may be, never as endings and MIME types", ctx do
    {:ok, view, _html} = open_knowledge(ctx.master_conn)
    render_async(view)
    pick_file(view)
    form = view |> element("#knowledge-capture-form-0-form") |> render() |> unmarked()

    assert form =~ "PDF, text, Markdown, CSV, a web page or a recording"
    refute form =~ "Accepted"
  end

  describe "Add a note, A file" do
    setup ctx do
      media_admin =
        create_user_with_permissions!(
          MishkaAutomation.Test.KnowledgePageCase.admin_permissions() ++
            ["admin:dashboard:runtime:media"],
          site_id: ctx.site.id
        )

      %{media_conn: log_in(build_conn_for_host(), media_admin)}
    end

    test "leads to Capture's upload for a person who may add files, and no other", ctx do
      {:ok, plain, _html} = open_knowledge(ctx.site_admin_conn)
      render_async(plain)
      refute has_element?(plain, "[data-testid=knowledge-note-upload]")

      for conn <- [ctx.media_conn, ctx.master_conn] do
        view = noting(conn)
        refute has_element?(view, "[id^=knowledge-capture-form] input[type=file]")

        view |> element("[data-testid=knowledge-note-capture]") |> render_click()

        assert has_element?(view, "#knowledge-capture-form-1-form input[type=file]")
        assert_push_event(view, "gervaz:exec-js", %{target: "knowledge-capture"})
      end
    end

    test "asks before what is typed in the note is lost", ctx do
      view = noting(ctx.media_conn)
      view |> form(@note_form, %{"form" => %{"title" => "Refunds"}}) |> render_change()
      view |> element("[data-testid=knowledge-note-capture]") |> render_click()

      assert render(view) =~ "Discard your changes?"
      refute has_element?(view, "[id^=knowledge-capture-form] input[type=file]")
      assert has_element?(view, @note_form <> " [name='form[title]'][value=Refunds]")
    end

    test "leaves what is typed in Capture as it is", ctx do
      view = noting(ctx.media_conn)
      link = %{"form" => %{"source" => "link", "url" => "https://docs.example.com/kept"}}
      view |> form("[id^=knowledge-capture-form] form", link) |> render_change()
      view |> element("[data-testid=knowledge-note-capture]") |> render_click()

      assert has_element?(
               view,
               "#knowledge-capture-form-0-form [value='https://docs.example.com/kept']"
             )
    end
  end

  # A page with Add a note open on A file.
  defp noting(conn) do
    {:ok, view, _html} = open_knowledge(conn)
    render_async(view)

    view
    |> element("[data-testid='knowledge-head-automation.knowledge.add_note']")
    |> render_click()

    view |> form(@note_form, %{"form" => %{"kind" => "file"}}) |> render_change()
    view
  end

  defp pdf_reader!(command) do
    was = Application.get_env(:mishka_automation, Pdf)
    on_exit(fn -> Application.put_env(:mishka_automation, Pdf, was) end)
    path = Path.expand("../support/fixtures/knowledge/#{command}", __DIR__)
    Application.put_env(:mishka_automation, Pdf, Keyword.put(was, :command, path))
  end

  # What the form says once a person picks File, uploads one and presses Save.
  defp kept_file(conn, name, type, content) do
    {:ok, view, _html} = open_knowledge(conn)
    render_async(view)
    pick_file(view)

    upload!(view, name, type, content)
    save(view, %{"source" => "file"})
    view |> element("#knowledge-capture-form-0-form") |> render() |> unmarked()
  end

  defp upload!(view, name, type, content) do
    view
    |> file_input("#knowledge-capture-form-0-form", :upload_knowledge_capture_form_0, [
      %{name: name, content: content, type: type}
    ])
    |> render_upload(name)
  end

  defp pick_file(view) do
    view
    |> form("[id^=knowledge-capture-form] form")
    |> render_change(%{"form" => %{"source" => "file"}})
  end

  defp project_memory_id(ctx, project) do
    MishkaAutomation.KnowledgeMemory
    |> Ash.Query.filter(project_id == ^project.id)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
    |> Map.get(:id)
  end
end
