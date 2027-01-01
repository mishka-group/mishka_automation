# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.KnowledgeSourcesPageTest do
  @moduledoc """
  Sources that capture by themselves on the Knowledge page (#238), as a master and as a site
  admin: Add a source opens its form and the source slides into the list; its switch turns it on
  or off; its drawer runs it now (or says it is off) and removes it with Undo.
  """
  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.Knowledge, only: [run_sources!: 0, serve_site: 1, source!: 3]

  alias MishkaAutomation.KnowledgeSource
  alias MishkaAutomation.SiteClock

  @feed {"application/rss+xml",
         ~s(<?xml version="1.0"?><rss version="2.0"><channel><title>News</title><item><guid>a</guid><title>Refunds take 14 days</title><link>https://docs.example.com/news/a</link><description>From the day the desk hears of it.</description></item></channel></rss>)}

  defp text(view, selector) do
    view
    |> settled()
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> LazyHTML.text()
    |> unmarked()
  end

  defp source(record),
    do: Ash.get!(KnowledgeSource, record.id, tenant: record.site_id, authorize?: false)

  test "a master and a site admin add a feed: it slides into the list, read every night", ctx do
    for {conn, n} <- [{ctx.master_conn, 1}, {ctx.site_admin_conn, 2}] do
      {:ok, view, _html} = open_knowledge(conn)
      assert has_element?(view, "[data-testid=knowledge-sources]")

      view |> element("[data-testid=knowledge-add-source]") |> render_click()
      assert has_element?(view, "[id^=knowledge-source-form] form")

      assert view |> render() |> unmarked() =~
               "A chat room in Telegram, Slack or Discord is one more card here once a chat channel plugin adds it."

      view
      |> form("[id^=knowledge-source-form] form")
      |> render_submit(%{
        "form" => %{
          "kind" => "feed",
          "address" => "https://docs.example.com/feed-#{n}.xml",
          "every" => "night",
          "memory_id" => ctx.memory.id,
          "cap" => "5",
          "hold_private" => "true"
        }
      })

      html = view |> settled() |> render() |> unmarked()
      assert html =~ "&quot;docs.example.com/feed-#{n}.xml&quot; was added."

      assert has_element?(
               view,
               "[data-testid=knowledge-source-row][data-kind=feed][data-on=true]",
               "docs.example.com/feed-#{n}.xml"
             )

      assert html =~ "Read every night at 03:00 · nothing kept yet"
    end
  end

  test "an address that is not https is said under its box and nothing is kept", ctx do
    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)
    view |> element("[data-testid=knowledge-add-source]") |> render_click()

    view
    |> form("[id^=knowledge-source-form] form")
    |> render_submit(%{
      "form" => %{
        "kind" => "feed",
        "address" => "http://docs.example.com/feed.xml",
        "memory_id" => ctx.memory.id,
        "cap" => "5"
      }
    })

    assert unmarked(render(view)) =~ "https://"
    assert Ash.read!(KnowledgeSource, tenant: ctx.site.id, authorize?: false) == []
  end

  test "the switch turns a source off and on; off, Run it now says so", ctx do
    added = source!(ctx.memory, ctx.site_admin, address: "https://docs.example.com/feed.xml")

    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      {:ok, view, _html} = open_knowledge(conn)

      view |> element("[data-testid=knowledge-source-switch]") |> render_click()
      assert unmarked(render(view)) =~ "is off. It keeps nothing new."
      refute source(added).on
      assert has_element?(view, "[data-testid=knowledge-source-row][data-on=false]")

      view |> element("[data-testid=knowledge-source-open]") |> render_click()
      assert has_element?(view, "[data-testid=knowledge-source-drawer-body][data-on=false]")
      view |> element("[data-testid=knowledge-source-run]") |> render_click()
      assert unmarked(render(view)) =~ "It is off. Turn it on first."

      view |> element("[data-testid=knowledge-source-switch]") |> render_click()
      assert source(added).on
      render_async(view)
      assert has_element?(view, "[data-testid=knowledge-source-row][data-on=true]")
    end
  end

  test "Run it now reads it, and its drawer says what the last run kept", ctx do
    serve_site(%{"/feed.xml" => @feed})
    added = source!(ctx.memory, ctx.site_admin, address: "https://docs.example.com/feed.xml")

    {:ok, view, _html} = open_knowledge(ctx.master_conn)
    view |> element("[data-testid=knowledge-source-open]") |> render_click()
    view |> element("[data-testid=knowledge-source-run]") |> render_click()
    assert unmarked(render(view)) =~ "is checking for something new."

    run_sources!()

    assert text(view, "[data-testid=knowledge-source-last-run]") =~ "1 found, 1 new kept"
    assert text(view, "[data-testid=knowledge-source-row]") =~ "1 kept on the last run"
    assert source(added).last_run["kept"] == 1
  end

  test "a source nobody answers says when it tries again", ctx do
    serve_site(%{"/feed.xml" => :no_connection})
    added = source!(ctx.memory, ctx.site_admin, address: "https://docs.example.com/feed.xml")

    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)
    view |> element("[data-testid=knowledge-source-open]") |> render_click()
    view |> element("[data-testid=knowledge-source-run]") |> render_click()
    run_sources!()

    at = added |> source() |> Map.fetch!(:next_run_at) |> SiteClock.text("%H:%M", added)

    assert text(view, "[data-testid=knowledge-source-row]") =~
             "could not be read, tries again at #{at}"

    last = text(view, "[data-testid=knowledge-source-last-run]")
    assert last =~ "It could not be read, it tries again at #{at}"
    assert last =~ "The address could not be reached."
  end

  test "Remove asks first, keeps the notes, and Undo brings the source back", ctx do
    added = source!(ctx.memory, ctx.site_admin, address: "https://docs.example.com/feed.xml")

    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)
    view |> element("[data-testid=knowledge-source-open]") |> render_click()
    view |> element("[data-testid=knowledge-source-remove]") |> render_click()
    assert unmarked(render(view)) =~ "The notes it already made stay where they are."

    render_submit(view, "question_confirm", %{})
    assert unmarked(render(view)) =~ "was removed."
    assert source(added).archived_at
    render_async(view)
    refute has_element?(view, "[data-testid=knowledge-source-row]")

    view |> element("[data-role=gervaz-toast-undo]") |> render_click()
    assert unmarked(render(view)) =~ "is back."
    refute source(added).archived_at
    render_async(view)
    assert has_element?(view, "[data-testid=knowledge-source-row]")
  end

  test "another site's source is never listed, and its id opens nothing", ctx do
    other = create_site!()
    stranger = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)
    {:ok, _made} = MishkaAutomation.Knowledge.ensure_memories(other.id)
    {:ok, theirs} = MishkaAutomation.Knowledge.site_memory(other.id)
    away = source!(theirs, stranger, address: "https://away.example.com/feed.xml")

    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)
    refute has_element?(view, "[data-testid=knowledge-source-row]")
    render_click(view, "knowledge_source", %{"id" => away.id})
    assert unmarked(render(view)) =~ "This source is gone."
    refute has_element?(view, "[data-testid=knowledge-source-drawer-body]")
  end

  test "a source of a person's notebook is on their own page alone, also as it is added", ctx do
    {:ok, theirs, _html} = open_knowledge(ctx.site_admin_conn)
    {:ok, masters, _html} = open_knowledge(ctx.master_conn)

    {:ok, notebook} = MishkaAutomation.Knowledge.notebook(ctx.site_admin, ctx.site.id)
    address = "https://docs.example.com/feed.xml?token=mine"
    own = source!(notebook, ctx.site_admin, address: address)

    assert text(theirs, "[data-testid=knowledge-source-row]") =~ "token=mine"
    refute text(masters, "[data-testid=knowledge-sources]") =~ "token=mine"
    refute has_element?(masters, "[data-testid=knowledge-source-row]")

    render_click(masters, "knowledge_source", %{"id" => own.id})
    assert unmarked(render(masters)) =~ "This source is gone."
  end
end
