# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.KnowledgeSiteAdminDayTest do
  @moduledoc """
  A site admin's day with Knowledge, through the real doors: a link and a file of the media
  library are captured (the link answered by a `Req.Test` stub, the file read through core's
  storage), placed in a project and in the notebook, found by words and, on the test embedder,
  by meaning; the note's page edits the link's note into a new version and asks to share it with
  the whole site; a master approves the request's card on Decisions, and only then does a reader
  outside the project find it. Another site never does.

  The note page and Decisions serve `localhost`, which the node caches, so this module runs on
  its own (`MishkaAutomation.Test.KnowledgePageCase`).
  """

  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.Knowledge

  require Ash.Query

  alias MishkaAutomation.Knowledge.Capture
  alias MishkaAutomation.{KnowledgeMemory, KnowledgeNote, KnowledgeNoteVersion}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Runtime.Media

  @page """
  <!DOCTYPE html>
  <html><head><title>Refund policy</title></head>
  <body>
    <nav><a href="/">Home</a></nav>
    <h1>Refund policy</h1>
    <p>A refund is paid within fourteen days of the request, to the card that paid.</p>
    <footer>Every page footer</footer>
  </body></html>
  """

  @concepts [["refund", "money back", "reimburse"], ["shipping", "delivery", "parcel"]]

  setup ctx do
    project =
      create_project!(%{name: "Support"}, actor: ctx.site_admin, tenant: ctx.site.id)

    {:ok, _made} = MishkaAutomation.Knowledge.ensure_memories(ctx.site.id)

    project_memory =
      KnowledgeMemory
      |> Ash.Query.filter(project_id == ^project.id)
      |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)

    %{
      project: project,
      project_memory: project_memory,
      member: reader(ctx.site, project: project),
      outsider: reader(ctx.site),
      media: media!(ctx.site)
    }
  end

  defp media!(site) do
    name = "parcels-#{System.unique_integer([:positive])}.md"
    relative = "/uploads/#{site.id}/media/#{name}"
    {:ok, %{active: path}} = Media.storage_paths(relative, site.id)
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, "# Parcels\n\nA parcel leaves the warehouse every Monday and Thursday.")
    on_exit(fn -> File.rm(path) end)

    MishkaCmsCore.Test.Factory.create_media!(
      site_id: site.id,
      name: name,
      format: "md",
      type: :documents,
      size: 64,
      relative_path: relative
    )
  end

  defp note(capture),
    do: Ash.get!(KnowledgeNote, capture.note_id, tenant: capture.site_id, authorize?: false)

  defp reload(note), do: Ash.get!(KnowledgeNote, note.id, tenant: note.site_id, authorize?: false)

  defp versions(note) do
    KnowledgeNoteVersion
    |> Ash.Query.filter(note_id == ^note.id)
    |> Ash.Query.sort(number: :asc)
    |> Ash.read!(tenant: note.site_id, authorize?: false)
  end

  defp toast?(view, text),
    do:
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.text()
      |> unmarked()
      |> String.contains?(text)

  defp captured!(ctx) do
    serve_page(@page)
    link = capture!("link", %{url: "https://help.example.com/refunds"}, ctx.site_admin)
    assert link.state == :asking

    assert {:ok, %{state: :saved, place: :project}} =
             Capture.place(link, :project, ctx.site_admin)

    file = capture!("file", %{media_id: ctx.media.id}, ctx.site_admin)
    assert file.state == :asking and file.kind == :file
    assert {:ok, %{state: :saved}} = Capture.place(file, :personal, ctx.site_admin)

    index!(ctx.site)
    embed!(ctx.site)
    %{refunds: note(link), parcels: note(file)}
  end

  test "captured, placed and found by words and by meaning, each by whom its place allows", ctx do
    stub_embedder(ctx.site, @concepts)
    %{refunds: refunds, parcels: parcels} = captured!(ctx)

    assert %{scope: :project, memory_id: memory_id, source: "help.example.com/refunds"} = refunds
    assert memory_id == ctx.project_memory.id
    assert %{scope: :personal, kind: :file} = parcels
    assert parcels.owner_id == ctx.site_admin.id

    ctx.site_admin
    |> search("refund fourteen days")
    |> assert_found(refunds, within: 1)
    |> refute_leaks(ctx.site_admin)

    ctx.site_admin |> search("parcel warehouse monday") |> assert_found(parcels, within: 1)

    meaning = search(ctx.member, "how do I get my money back")
    assert meaning.mode == :hybrid
    assert [%{note_id: first, share: %{words: +0.0}} | _rest] = meaning.hits
    assert first == refunds.id

    ctx.member |> search("parcel warehouse monday") |> refute_found(parcels)

    ctx.outsider
    |> search("refund fourteen days")
    |> refute_found(refunds)
    |> refute_found(parcels)

    other = create_site!()
    stranger = reader(other, permissions: ["admin:dashboard:automation:*"])
    result = search(stranger, "refund fourteen days")
    refute_found(result, refunds)
    refute_leaks(result, stranger)
  end

  test "the note page keeps an edit as a new version, asks to share it, and a master's yes on Decisions lets the site find it",
       ctx do
    %{refunds: refunds} = captured!(ctx)

    {:ok, page, _html} = open_knowledge(ctx.site_admin_conn, :note, refunds, tab: "versions")
    page |> element("[data-testid=knowledge-note-head-edit]") |> render_click()

    page
    |> form("#knowledge-note-edit-window form")
    |> render_submit(%{
      "form" => %{
        "title" => "Refund window",
        "summary" => "A refund is paid within fourteen days, to the card that paid.",
        "tag_line" => "refunds, billing",
        "what_changed" => "Named the window"
      }
    })

    assert toast?(page, "Saved as version 2.")
    assert %{version_number: 2, title: "Refund window"} = reload(refunds)
    assert [%{number: 1}, %{number: 2}] = versions(refunds)
    render_async(page)

    assert [newest, oldest] =
             page
             |> render()
             |> LazyHTML.from_fragment()
             |> LazyHTML.query("[data-testid=knowledge-note-version]")
             |> Enum.map(&(&1 |> LazyHTML.text() |> unmarked()))

    assert newest =~ "v2" and newest =~ "Named the window"
    assert oldest =~ "Marked old"

    index!(ctx.site)
    ctx.member |> search("refund window") |> assert_found(refunds, within: 1)

    {:ok, sharing, _html} = open_knowledge(ctx.site_admin_conn, :note, refunds, tab: "sharing")
    sharing |> element("[data-testid=knowledge-note-head-share]") |> render_click()

    sharing
    |> form("#knowledge-share-ask-window form")
    |> render_submit(%{"form" => %{"to_scope" => "site", "why" => "Every desk answers refunds."}})

    assert toast?(sharing, "Asked.")
    request = share_request(refunds)
    assert %{origin: :asked, to_scope: :site, state: :open} = request
    assert %{scope: :project} = reload(refunds)

    ctx.outsider |> search("refund window") |> refute_found(refunds)

    {:ok, decisions, _html} = live(ctx.master_conn, Routes.decisions_path(request.card_id))
    render_async(decisions)
    assert has_element?(decisions, "[data-testid=chosen-title]", "Refund window")
    decisions |> element("[data-testid=chosen-approve]") |> render_click()

    assert nil == share_request(refunds)
    assert %{scope: :site, state: :fresh} = reload(refunds)

    ctx.outsider
    |> search("refund window")
    |> assert_found(refunds, within: 1)
    |> refute_leaks(ctx.outsider)

    stranger = reader(create_site!(), permissions: ["admin:dashboard:automation:*"])
    stranger |> search("refund window") |> refute_found(refunds)
  end
end
