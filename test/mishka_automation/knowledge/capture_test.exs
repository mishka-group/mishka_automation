# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.CaptureTest do
  @moduledoc """
  Capture (#237): a link, a pasted text, a file of the media library or a chat message becomes a
  note in six steps, each written and told as it is reached, and asks where it belongs. A link is
  fetched once through core's SafeFetch, answered here by a `Req.Test` stub
  (`MishkaAutomation.Test.Knowledge.serve_page/2`), with names resolved by the suite's resolver;
  a file is read through core's media storage.
  """

  use MishkaAutomation.Test.Case, async: true

  import MishkaAutomation.Test.Knowledge

  doctest MishkaAutomation.Knowledge.Capture

  require Ash.Query

  alias MishkaAutomation.Knowledge.Capture
  alias MishkaAutomation.{KnowledgeCapture, KnowledgeMemory, KnowledgeNote, KnowledgeNoteVersion}
  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaCmsCore.Runtime.Media

  setup :automation_site

  @page """
  <!DOCTYPE html>
  <html><head><title>Your app already has an MCP server</title></head>
  <body>
    <nav><a href="/">Home</a> <a href="/blog">Blog</a></nav>
    <script>track()</script>
    <h1>Your app already has an MCP server</h1>
    <p>Ash resources answer tools an agent calls, with the same policies a page has.</p>
    <footer>Every page footer</footer>
  </body></html>
  """

  defp note(capture),
    do: Ash.get!(KnowledgeNote, capture.note_id, tenant: capture.site_id, authorize?: false)

  defp text(note) do
    KnowledgeNoteVersion
    |> Ash.Query.filter(note_id == ^note.id)
    |> Ash.read_one!(tenant: note.site_id, authorize?: false)
    |> Map.fetch!(:text)
  end

  defp project_memory(project) do
    KnowledgeMemory
    |> Ash.Query.filter(project_id == ^project.id)
    |> Ash.read_one!(tenant: project.site_id, authorize?: false)
  end

  # The capture's writes the job told, in order: all of them are in the mailbox once
  # `capture!/4` answers, since the job ran in the test's own process.
  defp told(seen) do
    receive do
      %Phoenix.Socket.Broadcast{payload: %{data: %KnowledgeCapture{} = data}} ->
        told([Enum.map(data.steps, &{&1["key"], &1["state"]}) | seen])
    after
      0 -> Enum.reverse(seen)
    end
  end

  defp states(capture), do: Enum.map(capture.steps, &{&1["key"], &1["state"]})

  describe "a link" do
    test "is fetched once, its page's text kept without its menu and scripts, in six steps told in order",
         ctx do
      serve_page(@page)
      endpoint = Application.fetch_env!(:mishka_cms_core, :endpoint)
      :ok = endpoint.subscribe("automation:knowledge_capture:#{ctx.site.id}:changed")

      capture =
        capture!(
          "link",
          %{url: "https://ash-hq.org/blog/your-app-already-has-an-mcp-server"},
          ctx.admin
        )

      assert capture.state == :asking
      assert capture.title == "Your app already has an MCP server"
      assert capture.kind == :web_page

      assert states(capture) == [
               {"fetch", "done"},
               {"clean", "done"},
               {"summarize", "done"},
               {"tag", "done"},
               {"embed", "running"},
               {"place", "running"}
             ]

      told = told([])

      assert [[], [{"fetch", "running"}] | _rest] = told
      assert List.last(told) == states(capture)
      assert Enum.map(told, &length/1) == Enum.sort(Enum.map(told, &length/1))

      note = note(capture)
      assert note.scope == :personal and note.owner_id == ctx.admin.id
      assert note.source == "ash-hq.org/blog/your-app-already-has-an-mcp-server"
      assert "ash-hq.org" in note.tags
      assert text(note) =~ "Ash resources answer tools an agent calls"
      refute text(note) =~ "track()"
      refute text(note) =~ "Every page footer"

      [fetched | _rest] = Capture.shown(capture, nil)
      assert fetched.label == "Fetch"
      assert fetched.said =~ "Fetched once"
      assert Enum.at(Capture.shown(capture, nil), 2).said == "First lines kept, no model is set"

      serve_page("<h1>Changed later</h1><p>Another text.</p>")
      index!(ctx.site)
      refute text(note(capture)) =~ "Another text"
    end

    test "naming an address inside this network is refused as it is captured, and keeps nothing",
         ctx do
      serve_page(@page)

      for url <- [
            "https://inside.example.com/admin",
            "https://127.0.0.1/admin",
            "https://10.0.0.7/",
            "https://[::1]/",
            "https://localhost/x",
            "https://LocalHost:4030/x",
            "https://app.localhost/x"
          ] do
        assert {:error, "The address points inside a private network."} =
                 Capture.start("link", %{url: url}, ctx.admin)
      end

      assert [] = KnowledgeCapture |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    end

    test "a redirect is checked before it is followed: one that turns inside is refused", ctx do
      serve_page(fn conn ->
        conn
        |> Plug.Conn.put_resp_header("location", "https://inside.example.com/secret")
        |> Plug.Conn.send_resp(302, "")
      end)

      capture = capture!("link", %{url: "https://docs.example.com/moved"}, ctx.admin)
      assert capture.state == :failed
      assert capture.failure == "The address points inside a private network."
    end

    test "a page that only sends its reader on is not kept: where it points is, by its own address",
         ctx do
      stub = fn to ->
        {"text/html",
         ~s(<!DOCTYPE html><html><head><title>Moved</title><meta http-equiv="Refresh" content="0; URL='#{to}'"></head><body>Redirecting to: #{to}</body></html>)}
      end

      serve_site(%{
        "/old" => stub.("/older"),
        "/older" => stub.("https://docs.example.com/new"),
        "/new" => {"text/html", @page},
        "/round" => stub.("/round-again"),
        "/round-again" => stub.("/round"),
        "/inside" => stub.("https://inside.example.com/secret")
      })

      read = &capture!("link", %{url: "https://docs.example.com" <> &1}, ctx.admin)

      kept = read.("/old")
      assert kept.title == "Your app already has an MCP server"
      assert note(kept).source == "docs.example.com/new"
      refute text(note(kept)) =~ "Redirecting to"

      assert %{state: :failed, note_id: nil, failure: round} = read.("/round")
      assert round == "The page sends its reader on too many times."

      assert %{state: :failed, note_id: nil, failure: inside} = read.("/inside")
      assert inside =~ "The address points inside a private network."
    end

    test "a page larger than the cap, or of a kind that is not a page, is refused", ctx do
      serve_page(String.duplicate("a", 5_000_001), "text/plain")
      big = capture!("link", %{url: "https://docs.example.com/huge"}, ctx.admin)
      assert big.failure =~ "larger than"

      serve_page("PNG", "image/png")
      picture = capture!("link", %{url: "https://docs.example.com/logo"}, ctx.admin)
      assert picture.failure == "The address answered a kind of file that is not accepted here."
    end

    test "a feed says to add it as a source, after one request, and keeps nothing", ctx do
      rss =
        ~s(<?xml version="1.0"?><rss version="2.0"><channel><title>Blog</title><item><guid>1</guid><title>Hello</title></item></channel></rss>)

      atom =
        ~s(<feed xmlns="http://www.w3.org/2005/Atom"><entry><id>1</id><title>Hello</title></entry></feed>)

      serve_site(%{"/feed" => {"application/rss+xml", rss}, "/atom" => {"application/xml", atom}})

      for path <- ["/feed", "/atom"] do
        capture = capture!("link", %{url: "https://docs.example.com" <> path}, ctx.admin)
        assert capture.state == :failed
        assert capture.failure =~ "This address is a feed."
        assert capture.failure =~ "Sources that capture by themselves"
        assert capture.note_id == nil
        assert capture.title == "docs.example.com" <> path
        assert_received {:served, ^path}
        refute_received {:served, _again}
      end
    end

    test "a PDF is read through pdftotext", ctx do
      serve_page("%PDF-1.7\n\nRefunds take 14 days in full.", "application/pdf")
      capture = capture!("link", %{url: "https://docs.example.com/refunds.pdf"}, ctx.admin)
      assert capture.state == :asking
      assert capture.title == "refunds"
      assert text(note(capture)) =~ "Refunds take 14 days in full."
    end
  end

  describe "what a person gives is checked before anything is fetched" do
    test "each source says what is wrong in its own sentence", ctx do
      assert {:error, "A link starts with https:// and names a site."} =
               Capture.start("link", %{url: "http://example.com"}, ctx.admin)

      assert {:error, "A link starts with https:// and names a site."} =
               Capture.start("link", %{url: "https://intranet"}, ctx.admin)

      assert {:error, "There is nothing to save yet."} =
               Capture.start("text", %{text: "   "}, ctx.admin)

      assert {:error, "There is nothing to save yet."} =
               Capture.start("chat_message", %{}, ctx.admin)

      assert {:error, "Choose a file first."} = Capture.start("file", %{}, ctx.admin)

      assert {:error, "No installed source captures this."} =
               Capture.start("my_extension.ticket", %{}, ctx.admin)
    end

    test "a second capture while one runs is told to wait", ctx do
      assert {:ok, _running} = Capture.start("text", %{text: "Refunds take 14 days."}, ctx.admin)

      assert {:error, "It is being captured. One moment."} =
               Capture.start("text", %{text: "Another"}, ctx.admin)

      run_captures!()
      assert {:ok, _next} = Capture.start("text", %{text: "Another"}, ctx.admin)
    end

    test "a person who may not write Knowledge cannot capture", ctx do
      reader = reader(ctx.site)
      assert {:error, _forbidden} = Capture.start("text", %{text: "Refunds"}, reader)
    end
  end

  describe "hold back what looks private" do
    test "a text with a key waits for a person, and nothing of it is searched", ctx do
      capture =
        capture!(
          "text",
          %{text: "Deploy with the key sk_" <> "live_" <> "4eC39HqLyjWDarjtT1zdp7dc today."},
          ctx.admin
        )

      note = note(capture)
      assert note.state == :needs_approval
      assert note.held_reason =~ "It looks private"
      assert note.held_reason =~ "a key"
      assert %{"state" => "waiting", "said" => "held"} = Enum.at(capture.steps, 4)
      assert %{state: :held} = Capture.progress([capture])[capture.id]
      refute_found(search(ctx.admin, "deploy key"), note)
    end

    test "turned off, the note is kept and its item still holds back the private shapes", ctx do
      capture =
        capture!("text", %{text: "Write to desk@shop.co for refunds."}, ctx.admin,
          hold_private: false
        )

      assert note(capture).state == :fresh
      index!(ctx.site)
      assert %{state: :failed} = Capture.progress([capture])[capture.id]
    end
  end

  describe "what is captured is cleaned" do
    defp left_out(capture) do
      KnowledgeNoteVersion
      |> Ash.Query.filter(note_id == ^capture.note_id)
      |> Ash.read_one!(tenant: capture.site_id, authorize?: false)
      |> Map.fetch!(:left_out)
    end

    defp cleaned(capture),
      do: capture |> Capture.shown(nil) |> Enum.at(1) |> Map.fetch!(:said) |> unmarked()

    test "a page loses what says nothing, and its note keeps that with the reason", ctx do
      serve_page(
        "<!DOCTYPE html><h1>Mugs</h1><p>Skip to content</p><p>A blue mug holds 300 ml.</p><p>Share</p><p>© 2026 The shop</p>"
      )

      capture = capture!("link", %{url: "https://docs.example.com/mugs"}, ctx.admin)

      assert text(note(capture)) == "# Mugs\n\nA blue mug holds 300 ml."

      assert [
               %{"text" => "Skip to content", "by" => "frame_words", "at" => 1, "why" => why},
               %{"text" => "Share", "at" => 2},
               %{"text" => "© 2026 The shop", "by" => "licence"}
             ] = left_out(capture)

      assert why == "Words of the page's frame"
      assert Capture.left_out?(capture)
      assert cleaned(capture) =~ "Left out 3: 2 × Words of the page's frame, 1 × "
    end

    test "a page with nothing to leave out keeps its text, and a person's own words are not touched",
         ctx do
      serve_page("<!DOCTYPE html><p>A blue mug holds 300 ml.</p>")
      capture = capture!("link", %{url: "https://docs.example.com/mug"}, ctx.admin)
      assert {left_out(capture), cleaned(capture)} == {[], "Nothing to leave out"}
      refute Capture.left_out?(capture)

      for key <- ["text", "chat_message"] do
        capture = capture!(key, %{text: "Share\n\nShare"}, ctx.admin)
        assert text(note(capture)) == "Share\n\nShare"
        assert {left_out(capture), cleaned(capture)} == {nil, "Kept as it is written"}
      end
    end

    test "of an error page a person captures the question says so, and it may be kept", ctx do
      serve_page("<!DOCTYPE html><h1>Page not found</h1><p>Go back to the front page.</p>")
      capture = capture!("link", %{url: "https://docs.example.com/gone"}, ctx.admin)

      assert capture.state == :asking
      assert Capture.doubt(capture) == "an error page"
      assert {:ok, %{state: :saved}} = Capture.place(capture, :personal, ctx.admin)
    end
  end

  describe "a page nearly the same as a note the person may read" do
    setup ctx do
      old =
        for n <- 1..12,
            into: "",
            do: "<p>Rule #{n} of the returns desk names a shelf and a day.</p>"

      page = fn last -> "<!DOCTYPE html><h1>Returns</h1>" <> old <> "<p>#{last}</p>" end

      serve_page(page.("Refunds take 14 days."))
      first = capture!("link", %{url: "https://docs.example.com/v1/returns"}, ctx.admin)
      {:ok, _placed} = Capture.place(first, :personal, ctx.admin)
      index!(ctx.site)
      serve_page(page.("Refunds take 30 days."))

      %{first: note(first)}
    end

    defp again!(person),
      do: capture!("link", %{url: "https://docs.example.com/v2/returns"}, person)

    defp version(note) do
      note
      |> Ash.reload!(tenant: note.site_id, authorize?: false, load: [:current_version])
      |> Map.fetch!(:current_version)
    end

    test "is named with how much of it is the same, and both may be kept", ctx do
      capture = again!(ctx.admin)
      {id, title} = {ctx.first.id, ctx.first.title}

      assert %{"note_id" => ^id, "title" => ^title, "same" => same} = Capture.alike(capture)
      assert same in 70..99

      assert {:ok, placed} = Capture.place(capture, :personal, ctx.admin)
      refute placed.note_id == id
      assert version(ctx.first).text =~ "14 days"
      assert Capture.alike(placed) == nil
    end

    test "gives the other note its text as a new version, and its own note is archived", ctx do
      capture = again!(ctx.admin)
      assert {:ok, %{state: :saved} = ended} = Capture.replace(capture, ctx.admin)

      assert ended.note_id == ctx.first.id

      assert %{state: :archived} =
               KnowledgeNote
               |> Ash.Query.for_read(:with_archived, %{id: capture.note_id})
               |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)

      assert %{number: 2, text: text, what_changed: "The page was captured again."} =
               version(ctx.first)

      assert text =~ "30 days"
      assert {:error, :answered} = Capture.replace(capture, ctx.admin)
    end

    test "brings the mark of words from outside to the note that takes its text", ctx do
      Ash.Seed.update!(ctx.first, %{from_outside: false})
      assert {:ok, _ended} = ctx.admin |> again!() |> Capture.replace(ctx.admin)
      assert %{from_outside: true} = Ash.reload!(ctx.first, authorize?: false)
    end

    test "is never told of a note another person keeps for themselves", ctx do
      other = reader(ctx.site, permissions: ["admin:dashboard:automation:*"])
      capture = again!(other)
      assert capture.state == :asking
      assert Capture.alike(capture) == nil
      assert {:error, :answered} = Capture.replace(capture, other)

      assert {:error, "Only who captured it says where it belongs."} =
               Capture.replace(again!(ctx.admin), other)
    end

    test "says nothing of a page about something else", ctx do
      serve_page("<!DOCTYPE html><h1>Returns</h1><p>The returns desk is closed on Sunday.</p>")
      assert ctx.admin |> again!() |> Capture.alike() == nil
    end
  end

  describe "what the card says was done before it asks where it belongs" do
    defp told(summary, tags, embed, progress) do
      steps =
        for {key, {state, said, values}} <- [
              {"summarize", summary},
              {"tag", tags},
              {"embed", embed}
            ],
            do: %{"key" => key, "state" => state, "said" => said, "values" => values}

      %KnowledgeCapture{source: "text", steps: steps} |> Capture.told(progress) |> unmarked()
    end

    test "is each step's own sentence, and the short one only when a model and an embedder did it" do
      model = {"done", "model_summary", %{}}
      model_tags = {"done", "model_tags", %{"tags" => "a, b", "model_tags" => "b"}}
      lines = {"done", "first_lines", %{}}
      no_tags = {"done", "no_tags", %{}}
      late = %{"why" => "late"}
      cut = {"running", "embedding", %{}}
      embedded = %{state: :embedded, embedded: 2, pieces: 2}
      words = %{state: :words, embedded: 0, pieces: 2}

      for {summary, tags, embed, progress, expected} <- [
            {model, model_tags, cut, embedded, "It was summarized, tagged and embedded."},
            {model, model_tags, cut, words,
             "Summary by the model. Tagged by the model: b. Found by its words, no embedder is set."},
            {model, {"done", "model_no_tags", %{}}, cut, embedded,
             "Summary by the model. No tags found by the model. 2 pieces embedded."},
            {lines, no_tags, cut, words,
             "First lines kept, no model is set. Found by its words, no embedder is set."},
            {lines, {"done", "tagged", %{"tags" => "a"}}, cut, embedded,
             "First lines kept, no model is set. Tagged a. 2 pieces embedded."},
            {{"done", "first_lines", late}, {"done", "no_tags", late}, cut, nil,
             "First lines kept: the model took too long. Cutting it into pieces."},
            {lines, no_tags, cut, %{state: :embedding, embedded: 1, pieces: 2},
             "First lines kept, no model is set. Embedding 1 of 2."},
            {lines, no_tags, {"waiting", "held", %{"why" => "It looks private."}}, nil,
             "First lines kept, no model is set. It looks private."}
          ] do
        assert told(summary, tags, embed, progress) == expected
      end
    end
  end

  describe "where it belongs" do
    test "the project: the note leaves the notebook for the project's memory and is found there, never on another site",
         ctx do
      capture = capture!("text", %{text: "Refunds take 14 days in full."}, ctx.admin)
      memory = project_memory(ctx.project)

      assert {:ok, saved} = Capture.place(capture, :project, ctx.admin)
      assert saved.state == :saved and saved.place == :project and saved.input == nil
      assert List.last(Capture.shown(saved, nil)).said == "Saved to the project"

      note = note(saved)
      assert note.memory_id == memory.id and note.scope == :project
      assert note.project_id == ctx.project.id
      index!(ctx.site)

      member = reader(ctx.site, project: ctx.project)
      assert_found(search(member, "refunds"), note)

      other = create_site!()
      stranger = reader(other, permissions: ["admin:dashboard:automation:*"])
      result = search(stranger, "refunds")
      refute_found(result, note)
      refute_leaks(result, stranger)
    end

    test "this workflow: kept as the workflow's note of its project", ctx do
      workflow =
        MishkaAutomation.Test.Factory.create_workflow!([project_id: ctx.project.id], opts(ctx))

      capture =
        capture!(
          "chat_message",
          %{text: "Ship on Fridays only.", from: "Telegram · Newsroom"},
          ctx.admin
        )

      assert {:error, :choose} = Capture.place(capture, :workflow, ctx.admin)

      assert {:ok, saved} =
               Capture.place(capture, :workflow, ctx.admin, %{workflow_id: workflow.id})

      note = note(saved)
      assert note.scope == :workflow and note.workflow_id == workflow.id
      assert note.kind == :chat and note.source == "Telegram · Newsroom"
    end

    test "only me and the whole site keep it narrow: the whole site asks to share it", ctx do
      first = capture!("text", %{text: "A note for me."}, ctx.admin)
      assert {:ok, mine} = Capture.place(first, :personal, ctx.admin)
      assert note(mine).scope == :personal

      second = capture!("text", %{text: "A note for everyone."}, ctx.admin)
      assert {:ok, wide} = Capture.place(second, :site, ctx.admin)
      assert wide.place == :site
      assert note(wide).scope == :personal

      assert MishkaAutomationWeb.Templates.KnowledgeCapturedToday.pill(wide) ==
               {:ask, "Asks: share with the site?"}
    end

    test "only who captured it places it, and only while it asks", ctx do
      capture = capture!("text", %{text: "Refunds take 14 days."}, ctx.admin)
      other = reader(ctx.site, permissions: ["admin:dashboard:automation:*"])

      assert {:error, "Only who captured it says where it belongs."} =
               Capture.place(capture, :personal, other)

      {:ok, saved} = Capture.place(capture, :personal, ctx.admin)

      assert {:error, "It is not waiting for where it belongs."} =
               Capture.place(saved, :project, ctx.admin)
    end

    test "a caller that knows where it goes places it at once", ctx do
      memory = project_memory(ctx.project)

      capture =
        capture!("chat_message", %{text: "The office opens at nine."}, ctx.admin,
          place: :project,
          memory_id: memory.id
        )

      assert capture.state == :saved and capture.place == :project
      assert note(capture).memory_id == memory.id
    end
  end

  describe "a file of the media library" do
    setup ctx do
      name = "refunds-#{System.unique_integer([:positive])}.md"
      relative = "/uploads/#{ctx.site.id}/media/#{name}"
      {:ok, %{active: path}} = Media.storage_paths(relative, ctx.site.id)
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, "# Refunds\n\nThey take 14 days.")
      on_exit(fn -> File.rm(path) end)

      media =
        MishkaCmsCore.Test.Factory.create_media!(
          site_id: ctx.site.id,
          name: name,
          format: "md",
          type: :documents,
          size: 30,
          relative_path: relative
        )

      %{media: media, path: path}
    end

    test "is read through core's storage and kept as a file note", ctx do
      capture = capture!("file", %{media_id: ctx.media.id}, ctx.admin)
      assert capture.state == :asking
      assert capture.kind == :file
      assert text(note(capture)) =~ "They take 14 days."
      assert "md" in note(capture).tags
    end

    test "of another site is not found", ctx do
      other = create_site!()
      admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)
      capture = capture!("file", %{media_id: ctx.media.id}, admin)
      assert capture.failure == "This file is not in the media library of this site."
      assert capture.title == nil
    end

    test "that is a web page over the size is refused, but on a site that raised it", ctx do
      page = "<title>Refunds</title><p>" <> String.duplicate("They take 14 days. ", 80_000)
      other = create_site!()
      admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)
      rows = SiteLimits.rows(other.id)
      assert {:ok, _saved} = SiteLimits.save(admin, other.id, rows, %{"page_bytes" => 2_000})

      assert {:error, "This page is 1.6 MB, and at most 1 MB is read." <> _where} =
               Capture.readable("text/html", page, ctx.site.id)

      assert Capture.readable("text/html", page, other.id) == :ok

      file = media_file!(ctx.site, "refunds.html", page)

      assert %{failure: "This page is 1.6 MB, and at most 1 MB is read." <> _where} =
               capture!("file", %{media_id: file.id}, ctx.admin)

      file = media_file!(other, "refunds.html", page)
      assert %{state: :asking} = capture!("file", %{media_id: file.id}, admin)
    end

    test "that no format of Capture names is refused with a plain sentence", ctx do
      file = media_file!(ctx.site, "plan.pages", "bytes")
      capture = capture!("file", %{media_id: file.id}, ctx.admin)
      assert {capture.state, capture.note_id} == {:failed, nil}

      assert capture.failure ==
               "A file can be a PDF, a text, Markdown, CSV, a web page or a recording."
    end

    test "that cannot be read is named by the file's name", ctx do
      File.rm!(ctx.path)
      capture = capture!("file", %{media_id: ctx.media.id}, ctx.admin)
      assert capture.state == :failed
      assert capture.failure == "The file could not be read from where the site keeps it."
      assert capture.title == ctx.media.name
    end
  end

  test "a text whose person is gone fails, named by its first line", ctx do
    {:ok, capture} = Capture.start("text", %{text: "# Refunds\nThey take 14 days."}, ctx.admin)
    {:ok, ended} = Capture.run(capture, nil)
    assert ended.state == :failed
    assert ended.failure == "Whoever captured it is gone."
    assert ended.title == "Refunds"
    assert ended.input == nil
  end

  describe "Add a note's link and file" do
    test "a link is fetched once when the note is saved, never while the form is checked", ctx do
      serve_page(@page)

      form =
        KnowledgeNote
        |> Ash.Changeset.for_create(
          :add,
          %{memory_id: nil, scope: :personal, title: "MCP", link: "https://ash-hq.org/blog/mcp"},
          actor: ctx.admin,
          tenant: ctx.site.id
        )

      assert form.valid?
      assert {:ok, note} = Ash.create(form)
      assert note.kind == :web_page
      assert note.source == "ash-hq.org/blog/mcp"
      assert text(note) =~ "Ash resources answer tools"
    end

    test "a link that cannot be fetched keeps no note, and says why", ctx do
      assert {:error, error} =
               KnowledgeNote
               |> Ash.Changeset.for_create(
                 :add,
                 %{scope: :personal, title: "Inside", link: "https://inside.example.com/x"},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )
               |> Ash.create()

      assert Capture.sentence(error) == "The address points inside a private network."

      assert {:error, _none} =
               Ash.create(KnowledgeNote, %{scope: :personal, title: "Empty"},
                 action: :add,
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )
    end
  end

  describe "telemetry" do
    test "a capture's job is one span with what it kept and how it ended, never its text", ctx do
      ref = watch_telemetry([Capture.span_event() ++ [:stop]])
      capture!("text", %{text: "Refunds take 14 days."}, ctx.admin)

      assert_receive {[:mishka_cms, :automation_knowledge, :capture, :stop], ^ref, _measures,
                      meta}

      assert %{source: "text", kept: true, held: false, outcome: :asking} = meta
      refute Map.has_key?(meta, :text)
    end
  end

  test "a person reads only their own captures", ctx do
    capture = capture!("text", %{text: "Refunds take 14 days."}, ctx.admin)
    other = reader(ctx.site, permissions: ["admin:dashboard:automation:*"])

    assert [%{id: id}] =
             Ash.read!(KnowledgeCapture, action: :today, actor: ctx.admin, tenant: ctx.site.id)

    assert id == capture.id
    assert [] = Ash.read!(KnowledgeCapture, action: :today, actor: other, tenant: ctx.site.id)
  end
end
