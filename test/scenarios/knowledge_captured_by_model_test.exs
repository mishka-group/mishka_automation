# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.KnowledgeCapturedByModelTest do
  @moduledoc """
  Capture with a model of the site (#312), through the real doors: a site admin captures a page,
  a file of the media library and a chat message on the Knowledge page; each note has the model's
  summary and tags on its own page and is found by its words, and the three questions are the
  site's spend. A run of a workflow then reads the captured page. Another site finds nothing.

  The provider is the stand-in (`MishkaAutomation.Test.AI`), the page a `Req.Test` stub. It
  serves `localhost`, so this module runs on its own (`MishkaAutomation.Test.KnowledgePageCase`).
  """

  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.ConnCase, only: [settled: 1]
  import MishkaAutomation.Test.Knowledge, except: [note!: 1, note!: 2]

  alias MishkaAutomation.Knowledge.Capture
  alias MishkaAutomation.{KnowledgeCapture, KnowledgeNote, Run, Usage}
  alias MishkaAutomation.Test.AI
  alias MishkaCmsCore.Runtime.Media

  @page """
  <!DOCTYPE html>
  <html><head><title>New return rules</title></head>
  <body>
    <nav><a href="/">Home</a></nav>
    <main><p>We use cookies on this site.</p>
    <p>From the first of March a parcel may come back within thirty days, to the Leeds address.</p></main>
  </body></html>
  """

  setup ctx do
    stand_in = AI.stand_in!()
    master = [actor: ctx.master, tenant: ctx.site.id]

    AI.provider!(
      stand_in,
      master ++ [job: "fast_cheap", prices: %{"stand-in-small" => {"1", "5"}}]
    )

    project = create_project!(%{name: "Shop"}, actor: ctx.site_admin, tenant: ctx.site.id)
    {:ok, _made} = MishkaAutomation.Knowledge.ensure_memories(ctx.site.id)
    %{stand_in: stand_in, project: project}
  end

  defp answers!(ctx, summary, tags) do
    answer = JSON.encode!(%{"summary" => summary, "tags" => tags})
    AI.expect_call(ctx.stand_in, {:text, answer, usage: %{in: 1_000, out: 100}})
  end

  defp file!(site) do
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

  defp steps(html) do
    html
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=knowledge-capture-step]")
    |> LazyHTML.attribute("title")
    |> Enum.map(&unmarked/1)
  end

  defp captured_on_page!(ctx, url) do
    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)

    view
    |> form("[id^=knowledge-capture-form] form")
    |> render_submit(%{"form" => %{"source" => "link", "url" => url}})

    run_captures!()
    said = view |> settled() |> render() |> steps()

    view
    |> element("[data-testid=knowledge-capture-place][data-place=project]")
    |> render_click()

    render_async(view)
    assert has_element?(view, "[data-testid=knowledge-captured-row]", "summary and")
    capture = Ash.read_one!(KnowledgeCapture, tenant: ctx.site.id, authorize?: false)
    {said, capture}
  end

  test "a page, a file and a chat message get the model's summary and tags, are found, and count once each",
       ctx do
    serve_page(@page)
    summary = "Parcels may now be returned within thirty days, to the Leeds address."
    answers!(ctx, summary, ["returns", "supplier"])

    {said, link} = captured_on_page!(ctx, "https://supplier.example.com/returns")
    assert "Summary by the model" in said
    assert "Tagged by the model: returns, supplier" in said
    assert %{state: :saved, place: :project} = link
    returns = note(link)
    assert returns.summary == summary
    assert returns.tags == ["supplier.example.com", "returns", "supplier"]

    answers!(ctx, "Parcels leave twice a week.", ["shipping"])
    file = capture!("file", %{media_id: file!(ctx.site).id}, ctx.site_admin)
    assert %{summary: "Parcels leave twice a week.", tags: ["md", "shipping"]} = note(file)
    {:ok, _saved} = Capture.place(file, :personal, ctx.site_admin)

    answers!(ctx, "Orders ship on Fridays only.", ["orders"])

    chat =
      capture!(
        "chat_message",
        %{text: "Ship the blue mugs on Fridays only.", from: "Telegram · Newsroom"},
        ctx.site_admin
      )

    assert %{summary: "Orders ship on Fridays only.", tags: ["orders"]} = note(chat)

    index!(ctx.site)
    admin = ctx.site_admin
    admin |> search("parcel thirty days") |> assert_found(returns) |> refute_leaks(admin)
    admin |> search("warehouse Monday") |> assert_found(note(file))
    admin |> search("blue mugs Fridays") |> assert_found(note(chat))

    {:ok, _view, html} = open_knowledge(ctx.site_admin_conn, :note, returns)
    assert html |> LazyHTML.from_fragment() |> LazyHTML.text() =~ summary

    usages = Ash.read!(Usage, tenant: ctx.site.id, authorize?: false)
    assert [_page, _file, _chat] = usages
    assert Enum.all?(usages, &(&1.job == "fast_cheap" and &1.started_by_id == admin.id))

    assert usages
           |> Enum.map(& &1.cost)
           |> Enum.reduce(&Decimal.add/2)
           |> Decimal.equal?("0.0045")

    assert Ash.read!(Run, tenant: ctx.site.id, authorize?: false) == []

    stranger = reader(create_site!(), permissions: ["admin:dashboard:automation:*"])
    stranger |> search("parcel thirty days") |> refute_found(returns)
  end

  test "a run of the project reads the page the model summarized, and asks the model nothing",
       ctx do
    serve_page(@page)
    answers!(ctx, "Returns take thirty days.", ["returns"])
    {_said, link} = captured_on_page!(ctx, "https://supplier.example.com/returns")
    index!(ctx.site)

    author =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

    find = %{
      "id" => "find",
      "group" => "desk",
      "type" => "knowledge.search",
      "name" => "Search Knowledge",
      "settings" => %{"query" => "{{input.question}}"}
    }

    workflow =
      published_workflow!(
        %{
          project_id: ctx.project.id,
          draft: %{
            "meta" => %{"name" => "Return desk"},
            "triggers" => [%{"type" => "manual"}],
            "groups" => [%{"key" => "desk", "name" => "Desk"}],
            "steps" => [find]
          }
        },
        opts(ctx, author)
      )

    input = %{"question" => "within how many days may a parcel come back"}
    run = start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx, author))
    drain()

    run = Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false)
    assert run.state == :succeeded
    assert [%{"title" => title} | _more] = run.data["steps"]["find"]["output"]["hits"]
    assert title == note(link).title
    assert [_the_capture] = Ash.read!(Usage, tenant: ctx.site.id, authorize?: false)
  end
end
