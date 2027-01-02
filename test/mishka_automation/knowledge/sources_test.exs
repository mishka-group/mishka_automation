# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.SourcesTest do
  @moduledoc """
  Sources that capture by themselves (#238): a crawl, a feed and a folder, each run a set of
  captures through the capture path (#237) into its memory. Sites and feeds are answered by a
  `Req.Test` stub (`MishkaAutomation.Test.Knowledge.serve_site/1`), no internet; the clock of a
  run is its `now:` option.
  """

  use MishkaAutomation.Test.Case, async: true
  use Oban.Testing, repo: MishkaAutomation.Repo

  import MishkaAutomation.Test.Knowledge
  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  doctest MishkaAutomation.Knowledge.Sources

  require Ash.Query

  alias MishkaAutomation.Knowledge
  alias MishkaAutomation.Knowledge.{Capture, LeftOut, Sources}
  alias MishkaAutomation.Knowledge.Source.Crawl

  alias MishkaAutomation.{
    KnowledgeCapture,
    KnowledgeMemory,
    KnowledgeNote,
    KnowledgeNoteVersion,
    KnowledgeSource,
    KnowledgeSourceEntry
  }

  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaCmsCore.Accounts.AdminSite

  setup :automation_site

  setup ctx do
    memory =
      KnowledgeMemory
      |> Ash.Query.filter(project_id == ^ctx.project.id)
      |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)

    %{memory: memory}
  end

  defp page(title, body, links \\ []) do
    anchors = Enum.map_join(links, " ", &~s(<a href="#{&1}">#{&1}</a>))

    "<html><head><title>#{title}</title></head><body><h1>#{title}</h1><p>#{body}</p>#{anchors}</body></html>"
  end

  defp feed(entries) do
    items =
      Enum.map_join(entries, "\n", fn {id, title, text} ->
        "<item><guid>#{id}</guid><title>#{title}</title><link>https://docs.example.com/news/#{id}</link><description>#{text}</description></item>"
      end)

    {"application/rss+xml",
     ~s(<?xml version="1.0"?><rss version="2.0"><channel><title>News</title>#{items}</channel></rss>)}
  end

  defp notes(memory) do
    KnowledgeNote
    |> Ash.Query.filter(memory_id == ^memory.id)
    |> Ash.read!(tenant: memory.site_id, authorize?: false)
  end

  defp entries(source) do
    KnowledgeSourceEntry
    |> Ash.Query.filter(source_id == ^source.id)
    |> Ash.read!(tenant: source.site_id, authorize?: false)
    |> Map.new(&{&1.key, &1.state})
  end

  defp versions(note) do
    KnowledgeNoteVersion
    |> Ash.Query.filter(note_id == ^note.id)
    |> Ash.count!(tenant: note.site_id, authorize?: false)
  end

  defp served do
    receive do
      {:served, path} -> [path | served()]
    after
      0 -> []
    end
  end

  describe "a schedule" do
    test "every hour, night or week has its next time after now, in the site's time zone" do
      from = ~U[2026-12-20 10:15:00Z]

      assert Sources.next_run(:hour, nil, from) == ~U[2026-12-20 11:00:00Z]
      assert Sources.next_run(:night, nil, from) == ~U[2026-12-21 03:00:00Z]
      assert Sources.next_run(:week, nil, from) == ~U[2026-12-21 03:00:00Z]
      assert Sources.next_run(:week, nil, ~U[2026-12-21 04:00:00Z]) == ~U[2026-12-28 03:00:00Z]
    end
  end

  describe "a crawl" do
    setup do
      %{
        site: %{
          "/robots.txt" => {"text/plain", "User-agent: *\nDisallow: /docs/private\n"},
          "/docs" =>
            page("Docs", "Start here.", [
              "/docs/refunds",
              "/docs/private/keys",
              "https://other.example.org/away"
            ]),
          "/docs/refunds" => page("Refunds", "Refunds take 14 days.", ["/docs/shipping"]),
          "/docs/shipping" => page("Shipping", "We ship in two days."),
          "/docs/private/keys" => page("Keys", "Never read this.")
        }
      }
    end

    test "keeps the allowed pages of the site and none robots.txt forbids, nor another site's",
         ctx do
      serve_site(ctx.site)
      ref = watch_telemetry([Crawl.refused_event()])

      source =
        source!(ctx.memory, ctx.admin,
          kind: "crawl",
          address: "https://docs.example.com/docs",
          depth: :near
        )

      ran = run_source!(source)

      assert %{"found" => 3, "kept" => 3, "refused" => 2} = ran.last_run
      assert ran.state == :idle
      refute "/docs/private/keys" in served()

      titles = ctx.memory |> notes() |> Enum.map(& &1.title) |> Enum.sort()
      assert titles == ["Docs", "Refunds", "Shipping"]

      assert_received {_event, ^ref, _count, %{reason: :robots}}
      assert_received {_event, ^ref, _count, %{reason: :other_site}}
    end

    test "a second run keeps only what changed, as a new version of its note; a page gone keeps its note",
         ctx do
      serve_site(ctx.site)

      source =
        source!(ctx.memory, ctx.admin, kind: "crawl", address: "https://docs.example.com/docs")

      run_source!(source)

      changed =
        ctx.site
        |> Map.put("/docs/refunds", page("Refunds", "Refunds now take 7 days."))
        |> Map.put("/docs", page("Docs", "Start here.", ["/docs/refunds"]))

      serve_site(changed)
      ran = run_source!(Ash.reload!(source, authorize?: false))

      assert %{"found" => 2, "kept" => 0, "changed" => 2, "unchanged" => 0, "gone" => 1} =
               Map.take(ran.last_run, ~w(found kept changed unchanged gone))

      refunds = ctx.memory |> notes() |> Enum.find(&(&1.title == "Refunds"))
      assert versions(refunds) == 2
      assert length(notes(ctx.memory)) == 3
      assert entries(source)["https://docs.example.com/docs/shipping"] == :gone

      serve_site(changed)
      again = run_source!(Ash.reload!(source, authorize?: false))
      assert %{"kept" => 0, "changed" => 0, "unchanged" => 2} = again.last_run
    end

    test "a page nested too deeply is one that could not be read, and the start says so", ctx do
      deep = page("Refunds", String.duplicate("<div>", 2_000))
      address = "https://docs.example.com/docs"

      serve_site(%{ctx.site | "/docs/refunds" => deep})
      ran = ctx.memory |> source!(ctx.admin, kind: "crawl", address: address) |> run_source!()
      assert %{"found" => 1, "kept" => 1, "failed" => 1} = ran.last_run

      serve_site(%{ctx.site | "/docs" => deep})
      ran = ran |> Ash.reload!(authorize?: false) |> run_source!()
      assert ran.last_run["sentence"] == "This page is nested too deeply to be read."
    end

    test "a page over the size its site reads could not be read, and is read once the site raises it",
         ctx do
      long = page("Refunds", String.duplicate("They take 14 days. ", 80_000))
      serve_site(%{ctx.site | "/docs" => long})

      ran =
        ctx.memory
        |> source!(ctx.admin, kind: "crawl", address: "https://docs.example.com/docs")
        |> run_source!()

      assert ran.last_run["sentence"] ==
               ~s(This page is 1.6 MB, and at most 1 MB is read. The setting is "Largest web page to read" in Settings, under Limits.)

      site_id = ctx.memory.site_id
      raised = %{"page_bytes" => 2_000}
      assert {:ok, _saved} = SiteLimits.save(ctx.admin, site_id, SiteLimits.rows(site_id), raised)

      ran = ran |> Ash.reload!(authorize?: false) |> run_source!()
      assert %{"found" => 1, "kept" => 1, "failed" => 0} = ran.last_run
    end

    test "a page that only sends its reader on is never kept: its target is read in its place",
         ctx do
      stub = fn to ->
        {"text/html",
         ~s(<html><head><meta http-equiv="refresh" content="0; url=#{to}"></head><body>Redirecting</body></html>)}
      end

      serve_site(
        Map.merge(ctx.site, %{
          "/old" => stub.("/docs"),
          "/moved" => stub.("/docs/private/keys"),
          "/away" => stub.("https://other.example.org/here")
        })
      )

      run = fn path, depth ->
        address = "https://docs.example.com" <> path

        ctx.memory
        |> source!(ctx.admin, kind: "crawl", address: address, depth: depth)
        |> run_source!()
      end

      assert %{"found" => 1, "kept" => 1} = run.("/old", :page).last_run
      assert Enum.map(notes(ctx.memory), & &1.title) == ["Docs"]

      assert %{"found" => 0, "refused" => 1} = run.("/moved", :page).last_run
      refute "/docs/private/keys" in served()

      assert unmarked(run.("/away", :near).last_run["sentence"]) =~
               "sends its reader on to another site, https://other.example.org"

      assert length(notes(ctx.memory)) == 1
    end

    test "only this page reads the one page", ctx do
      serve_site(ctx.site)

      source =
        source!(ctx.memory, ctx.admin,
          kind: "crawl",
          address: "https://docs.example.com/docs",
          depth: :page
        )

      assert %{"found" => 1, "kept" => 1} = run_source!(source).last_run
    end
  end

  describe "a crawl of a site with a frame" do
    setup ctx do
      pages =
        for name <- ~w(mug cup plate bowl), into: %{} do
          {"/" <> name,
           "<!DOCTYPE html><h1>#{name}</h1><p>اسألنا في أي وقت</p><p>The #{name} is fired twice.</p>"}
        end

      links = Enum.map_join(Map.keys(pages), &~s(<a href="#{&1}">#{&1} of the shop</a> ))

      site =
        Map.merge(pages, %{
          "/" => "<!DOCTYPE html><h1>Shop</h1><p>What we make, by hand: #{links}</p>",
          "/old" => "<!DOCTYPE html><h1>Page not found</h1><p>It may have moved.</p>"
        })

      %{
        pages:
          update_in(
            site["/"],
            &(&1 <> ~s(<p>Or the <a href="/old">old one</a> of last year.</p>))
          )
      }
      |> Map.put(
        :source,
        source!(ctx.memory, ctx.admin, kind: "crawl", address: "https://docs.example.com/")
      )
    end

    test "leaves the frame out of each note with its reason, and an error page out of the memory",
         ctx do
      serve_site(ctx.pages)
      ran = run_source!(ctx.source)

      assert %{"found" => 5, "kept" => 5, "left_out" => %{"error_page" => 1}} = ran.last_run

      for %{title: title} = note when title != "Shop" <- notes(ctx.memory) do
        %{current_version: version} = Ash.load!(note, :current_version, authorize?: false)
        assert version.text == "# #{title}\n\nThe #{title} is fired twice."
        assert [%{"text" => "اسألنا في أي وقت", "by" => "every_page"}] = version.left_out
      end
    end

    test "changes no note when only the frame changed, and keeps what a person brought back",
         ctx do
      serve_site(ctx.pages)
      ran = run_source!(ctx.source)
      note = ctx.memory |> notes() |> Enum.find(&(&1.title == "mug"))
      %{current_version: version} = Ash.load!(note, :current_version, authorize?: false)
      {:ok, text, left_out} = LeftOut.back(version.text, version.left_out, 0)

      note
      |> Ash.Changeset.for_update(:edit, %{text: text},
        tenant: ctx.site.id,
        actor: ctx.admin,
        context: %{left_out: left_out}
      )
      |> Ash.update!()

      serve_site(
        Map.new(ctx.pages, fn {path, page} -> {path, String.replace(page, "اسألنا", "راسلنا")} end)
      )

      assert %{"changed" => 0, "unchanged" => 5} = run_source!(ran).last_run

      serve_site(Map.update!(ctx.pages, "/mug", &String.replace(&1, "twice", "three times")))
      assert %{"changed" => 1, "unchanged" => 4} = run_source!(ran).last_run
      assert text_of(note) == "# mug\n\nاسألنا في أي وقت\n\nThe mug is fired three times."
    end

    defp text_of(note) do
      %{version_number: number} = Ash.reload!(note, authorize?: false, tenant: note.site_id)

      KnowledgeNoteVersion
      |> Ash.Query.filter(note_id == ^note.id and number == ^number)
      |> Ash.read_one!(tenant: note.site_id, authorize?: false)
      |> Map.fetch!(:text)
    end
  end

  describe "an address nobody answers" do
    test "is read again after 10, 30 and 60 minutes, then at its next night", ctx do
      source = source!(ctx.memory, ctx.admin, address: "https://docs.example.com/feed.xml")
      serve_site(%{"/feed.xml" => :no_connection})

      {last, at} =
        for {minutes, tries} <- [{10, 1}, {30, 2}, {60, 3}],
            reduce: {source, ~U[2026-12-20 10:00:00Z]} do
          {source, now} ->
            ran = run_source!(source, now: now)

            assert %{"sentence" => "The address could not be reached.", "tries" => ^tries} =
                     ran.last_run

            assert DateTime.diff(ran.next_run_at, now, :minute) == minutes
            {ran, ran.next_run_at}
        end

      ran = run_source!(last, now: at)
      assert ran.last_run == %{"sentence" => "The address could not be reached."}
      assert DateTime.compare(ran.next_run_at, ~U[2026-12-21 03:00:00Z]) == :eq

      assert %{"tries" => 1} = run_source!(ran, now: ran.next_run_at).last_run
    end

    test "is read as ever once it answers", ctx do
      source = source!(ctx.memory, ctx.admin, address: "https://docs.example.com/feed.xml")
      serve_site(%{"/feed.xml" => 503})
      away = run_source!(source, now: ~U[2026-12-20 10:00:00Z])
      assert away.last_run["tries"] == 1

      serve_site(%{"/feed.xml" => feed([{"a", "Refunds", "14 days."}])})
      ran = run_source!(away, now: away.next_run_at)
      assert %{"kept" => 1} = ran.last_run
      refute ran.last_run["tries"]
      assert DateTime.compare(ran.next_run_at, ~U[2026-12-21 03:00:00Z]) == :eq
    end

    test "never comes back later than its own next time", ctx do
      source =
        source!(ctx.memory, ctx.admin, address: "https://docs.example.com/feed.xml", every: :hour)

      serve_site(%{"/feed.xml" => :no_answer})

      ran = run_source!(source, now: ~U[2026-12-20 10:55:00Z])
      assert DateTime.compare(ran.next_run_at, ~U[2026-12-20 11:00:00Z]) == :eq
    end

    test "is not one that answered no", ctx do
      source = source!(ctx.memory, ctx.admin, address: "https://docs.example.com/feed.xml")

      for status <- [404, 410] do
        serve_site(%{"/feed.xml" => status})
        ran = run_source!(source, now: ~U[2026-12-20 10:00:00Z])
        refute ran.last_run["tries"]
        assert DateTime.compare(ran.next_run_at, ~U[2026-12-21 03:00:00Z]) == :eq
      end
    end

    test "says of a robots.txt that it could not be read, not that it does not allow", ctx do
      source =
        source!(ctx.memory, ctx.admin, kind: "crawl", address: "https://docs.example.com/docs")

      for robots <- [:no_connection, :no_answer, 500] do
        serve_site(%{"/robots.txt" => robots, "/docs" => page("Docs", "Start here.")})
        ran = run_source!(source)

        assert %{"sentence" => "The site's robots.txt could not be read.", "tries" => 1} =
                 ran.last_run

        assert served() == ["/robots.txt"]
      end

      serve_site(%{"/robots.txt" => {"text/plain", "User-agent: *\nDisallow: /"}})
      refused = run_source!(source)
      assert refused.last_run["sentence"] =~ "does not allow this page to be read"
      refute refused.last_run["tries"]
    end

    test "in the middle of a crawl is not gone from the site", ctx do
      pages = %{
        "/docs" => page("Docs", "Start here.", ["/docs/refunds", "/docs/shipping"]),
        "/docs/refunds" => page("Refunds", "Refunds take 14 days."),
        "/docs/shipping" => page("Shipping", "We ship in two days.")
      }

      serve_site(pages)

      source =
        source!(ctx.memory, ctx.admin, kind: "crawl", address: "https://docs.example.com/docs")

      ran = run_source!(source)
      assert ran.last_run["kept"] == 3

      serve_site(%{pages | "/docs/refunds" => 503})
      ran = run_source!(ran)
      assert %{"found" => 2, "failed" => 1, "gone" => 0} = ran.last_run

      serve_site(%{pages | "/docs/refunds" => 404})
      assert %{"failed" => 1, "gone" => 1} = run_source!(ran).last_run
    end
  end

  describe "the cap" do
    test "holds, the rest waits and is kept the next day", ctx do
      serve_site(%{
        "/feed.xml" => feed(for n <- 1..5, do: {"n#{n}", "News #{n}", "Item #{n} of the week."})
      })

      ref = watch_telemetry([Sources.capped_event()])

      source =
        source!(ctx.memory, ctx.admin, address: "https://docs.example.com/feed.xml", cap: 2)

      now = ~U[2026-12-20 10:00:00Z]

      ran = run_source!(source, now: now)

      assert %{"found" => 5, "kept" => 2, "waiting" => 3} = ran.last_run
      assert DateTime.compare(ran.next_run_at, ~U[2026-12-21 00:00:00Z]) == :eq
      assert_received {_capped, ^ref, %{count: 3}, %{source_id: id}}
      assert id == source.id
      assert length(notes(ctx.memory)) == 2

      again = run_source!(ran, now: DateTime.add(now, 1, :hour))
      assert again.last_run["capped"]
      assert length(notes(ctx.memory)) == 2

      tomorrow = run_source!(again, now: ~U[2026-12-21 03:00:00Z])
      assert %{"kept" => 2, "waiting" => 1, "unchanged" => 2} = tomorrow.last_run
      assert length(notes(ctx.memory)) == 4
    end
  end

  describe "a feed" do
    test "keeps each entry once by its id, in a run told by the capture span", ctx do
      serve_site(%{
        "/feed.xml" => feed([{"a", "Refunds", "14 days."}, {"b", "Shipping", "Two days."}])
      })

      ref = watch_telemetry([[:mishka_cms, :automation_knowledge, :capture, :stop]])

      source = source!(ctx.memory, ctx.admin, address: "https://docs.example.com/feed.xml")
      run_source!(source)

      assert_received {_stop, ^ref, _time, %{source_id: id, kept: 2, outcome: :ran}}
      assert id == source.id

      assert ctx.memory |> notes() |> Enum.map(& &1.title) |> Enum.sort() == [
               "Refunds",
               "Shipping"
             ]

      run_source!(Ash.reload!(source, authorize?: false))
      assert length(notes(ctx.memory)) == 2
    end

    test "into a shared memory asks to share each note with that memory, and a yes puts it there",
         ctx do
      serve_site(%{"/feed.xml" => feed([{"a", "Refunds", "14 days."}])})
      help = memory!(ctx.site, name: "Help centre", actor: ctx.admin)
      source = source!(help, ctx.admin, address: "https://docs.example.com/feed.xml")
      run_source!(source)

      assert [%{scope: :personal} = note] =
               KnowledgeNote |> Ash.read!(tenant: ctx.site.id, authorize?: false)

      assert %{to_scope: :site, to_memory_id: to} = request = share_request(note)
      assert to == help.id

      assert {:ok, %{state: :approved}} = decide_share(request, "approved", ctx.admin)

      assert [%{memory_id: memory_id, scope: :site}] = notes(help)
      assert memory_id == help.id
    end

    test "that cannot be read says so on the source and keeps nothing", ctx do
      serve_site(%{"/feed.xml" => 500})
      source = source!(ctx.memory, ctx.admin, address: "https://docs.example.com/feed.xml")

      ran = run_source!(source)
      assert ran.last_run["sentence"] =~ "500"
      assert notes(ctx.memory) == []
    end
  end

  describe "a folder" do
    test "keeps the files it can read, once, leaves a recording, and a changed file again", ctx do
      folder =
        MishkaCmsCore.Test.Factory.create_media_category!(site_id: ctx.site.id, name: "Policies")

      name = "refunds-#{System.unique_integer([:positive])}.md"
      relative = "/uploads/#{ctx.site.id}/media/#{name}"
      {:ok, %{active: path}} = MishkaCmsCore.Runtime.Media.storage_paths(relative, ctx.site.id)
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, "# Refunds\n\nThey take 14 days.")
      on_exit(fn -> File.rm(path) end)

      for {file, format} <- [{name, "md"}, {"logo.png", "png"}, {"talk.mp4", "mp4"}] do
        MishkaCmsCore.Test.Factory.create_media!(
          site_id: ctx.site.id,
          name: file,
          format: format,
          type: if(format == "md", do: :documents, else: :images),
          size: 30,
          relative_path:
            if(format == "md", do: relative, else: "/uploads/#{ctx.site.id}/media/#{file}"),
          media_category_id: folder.id
        )
      end

      source = source!(ctx.memory, ctx.admin, kind: "folder", folder_id: folder.id, address: nil)
      assert source.name =~ ~r/^Media · policies$/i

      ran = run_source!(source)
      assert %{"found" => 1, "kept" => 1} = ran.last_run
      assert [note] = notes(ctx.memory)
      assert note.kind == :file

      assert %{"kept" => 0, "unchanged" => 1} = run_source!(ran).last_run
    end
  end

  describe "a source that is off" do
    test "keeps nothing, and Run it now says so", ctx do
      serve_site(%{"/feed.xml" => feed([{"a", "Refunds", "14 days."}])})
      source = source!(ctx.memory, ctx.admin, address: "https://docs.example.com/feed.xml")

      off =
        source
        |> Ash.Changeset.for_update(:turn, %{on: false}, opts(ctx))
        |> Ash.update!()
        |> Ash.Changeset.for_update(:ran, %{next_run_at: DateTime.add(DateTime.utc_now(), -60)},
          tenant: ctx.site.id,
          authorize?: false
        )
        |> Ash.update!()

      run_sources!()
      assert notes(ctx.memory) == []

      assert {:error, error} =
               off |> Ash.Changeset.for_update(:run_now, %{}, opts(ctx)) |> Ash.update()

      assert Exception.message(error) =~ "It is off. Turn it on first."
    end

    test "on, Run it now queues its job on knowledge_capture, which keeps its notes", ctx do
      serve_site(%{"/feed.xml" => feed([{"a", "Refunds", "14 days."}])})
      source = source!(ctx.memory, ctx.admin, address: "https://docs.example.com/feed.xml")

      source |> Ash.Changeset.for_update(:run_now, %{}, opts(ctx)) |> Ash.update!()

      assert_enqueued(
        worker: MishkaAutomation.Knowledge.Workers.Source,
        queue: :knowledge_capture
      )

      run_sources!()
      assert [%{title: "Refunds"}] = notes(ctx.memory)
    end
  end

  describe "Remove" do
    test "keeps the notes, leaves the list, and Undo brings the source back", ctx do
      serve_site(%{"/feed.xml" => feed([{"a", "Refunds", "14 days."}])})
      source = source!(ctx.memory, ctx.admin, address: "https://docs.example.com/feed.xml")
      run_source!(source)

      removed = source |> Ash.Changeset.for_update(:remove, %{}, opts(ctx)) |> Ash.update!()
      assert removed.archived_at
      assert length(notes(ctx.memory)) == 1
      assert [] = page_results(MishkaAutomation.list_knowledge_sources!(opts(ctx)))

      removed |> Ash.Changeset.for_update(:bring_back, %{}, opts(ctx)) |> Ash.update!()
      assert [%{id: id}] = page_results(MishkaAutomation.list_knowledge_sources!(opts(ctx)))
      assert id == source.id
    end
  end

  describe "Edit" do
    test "changes how the source runs and leaves the notes it kept as they were", ctx do
      serve_site(%{"/feed.xml" => feed([{"a", "Refunds", "14 days."}])})
      source = source!(ctx.memory, ctx.admin, address: "https://docs.example.com/feed.xml")
      run_source!(source)
      [note] = notes(ctx.memory)

      edited =
        source
        |> Ash.Changeset.for_update(:edit, %{cap: 5, hold_private: false}, opts(ctx))
        |> Ash.update!()

      assert %{cap: 5, hold_private: false} = edited
      assert [same] = notes(ctx.memory)

      assert Map.take(same, [:id, :title, :memory_id, :scope, :state, :updated_at]) ==
               Map.take(note, [:id, :title, :memory_id, :scope, :state, :updated_at])

      assert versions(same) == 1
    end
  end

  describe "one address per memory" do
    defp add(ctx, memory, input) do
      KnowledgeSource
      |> Ash.Changeset.for_create(:add, Map.put(input, :memory_id, memory.id), opts(ctx))
      |> Ash.create()
    end

    test "the same feed twice in one memory is refused on the address, once removed it is not",
         ctx do
      address = "https://elixir-lang.org/atom.xml"
      first = source!(ctx.memory, ctx.admin, address: address)

      assert {:error, %Ash.Error.Invalid{errors: [error]}} =
               add(ctx, ctx.memory, %{kind: "feed", address: "  #{address} "})

      assert %{field: :address, message: "This memory already follows that address."} = error

      {:ok, site_memory} = MishkaAutomation.Knowledge.site_memory(ctx.site.id)
      assert {:ok, _other_memory} = add(ctx, site_memory, %{kind: "feed", address: address})
      assert {:ok, _crawl} = add(ctx, ctx.memory, %{kind: "crawl", address: address})

      first |> Ash.Changeset.for_update(:remove, %{}, opts(ctx)) |> Ash.update!()
      assert {:ok, _again} = add(ctx, ctx.memory, %{kind: "feed", address: address})
    end

    test "the database keeps one live row per address, so a race cannot add two", ctx do
      first = source!(ctx.memory, ctx.admin, address: "https://docs.example.com/feed.xml")

      row =
        first
        |> Map.take([:site_id, :memory_id, :by_id, :kind, :name, :address, :every])
        |> Map.put(:id, Ash.UUIDv7.generate())

      error = assert_raise Ash.Error.Invalid, fn -> Ash.Seed.seed!(KnowledgeSource, row) end
      assert Exception.message(error) =~ "This memory already follows that address."
    end

    test "the same folder twice in one memory is refused on the folder", ctx do
      folder =
        MishkaCmsCore.Test.Factory.create_media_category!(site_id: ctx.site.id, name: "Policies")

      source!(ctx.memory, ctx.admin, kind: "folder", folder_id: folder.id, address: nil)

      assert {:error, %Ash.Error.Invalid{errors: [error]}} =
               add(ctx, ctx.memory, %{kind: "folder", folder_id: folder.id})

      assert %{field: :folder_id, message: "This memory already follows that folder."} = error
    end
  end

  describe "what leaks" do
    test "another site's admin reads none of the sources, and may not add one to this memory",
         ctx do
      source = source!(ctx.memory, ctx.admin)
      other = create_site!()

      stranger =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      assert [] =
               page_results(
                 MishkaAutomation.list_knowledge_sources!(actor: stranger, tenant: other.id)
               )

      assert {:error, _forbidden} =
               Ash.get(KnowledgeSource, source.id, actor: stranger, tenant: other.id)

      assert {:error, error} =
               KnowledgeSource
               |> Ash.Changeset.for_create(
                 :add,
                 %{
                   kind: "feed",
                   address: "https://docs.example.com/feed.xml",
                   memory_id: ctx.memory.id
                 },
                 actor: stranger,
                 tenant: other.id
               )
               |> Ash.create()

      assert Exception.message(error) =~ "Pick a memory you may add notes to."
    end

    test "a source that fills a personal memory is read, changed and counted by its owner alone",
         ctx do
      [owner, other] =
        for _ <- 1..2,
            do:
              create_user_with_permissions!(["admin:dashboard:automation:*"],
                site_id: ctx.site.id
              )

      master = "*" |> List.wrap() |> create_user_with_permissions!([])
      master = AdminSite.acting(master, ctx.site.id)
      {:ok, notebook} = Knowledge.notebook(owner, ctx.site.id)

      own = source!(notebook, owner, address: "https://docs.example.com/feed.xml?token=mine")
      shared = source!(ctx.memory, owner, address: "https://docs.example.com/news.xml")

      for person <- [other, master] do
        by = [actor: person, tenant: ctx.site.id]
        listed = MishkaAutomation.list_knowledge_sources!(by ++ [page: [count: true]])

        assert %{count: 1, results: [%{id: id}]} = listed
        assert id == shared.id
        assert Ash.count!(KnowledgeSource, by) == 1
        assert {:error, _none} = Ash.get(KnowledgeSource, own.id, by)

        assert {:error, _none} =
                 own |> Ash.Changeset.for_update(:turn, %{on: false}, by) |> Ash.update()
      end

      by = [actor: owner, tenant: ctx.site.id]
      assert Ash.count!(KnowledgeSource, by) == 2

      assert %{on: false} =
               own |> Ash.Changeset.for_update(:turn, %{on: false}, by) |> Ash.update!()
    end

    test "a source's captures are not the person's Captured today", ctx do
      serve_site(%{"/feed.xml" => feed([{"a", "Refunds", "14 days."}])})

      ctx.memory
      |> source!(ctx.admin, address: "https://docs.example.com/feed.xml")
      |> run_source!()

      assert [_capture] = Ash.read!(KnowledgeCapture, tenant: ctx.site.id, authorize?: false)

      assert [] =
               KnowledgeCapture
               |> Ash.Query.for_read(:today, %{}, opts(ctx))
               |> Ash.read!()
               |> page_results()
    end

    test "an address of the server's own network is refused before it is kept", ctx do
      assert {:error, error} =
               KnowledgeSource
               |> Ash.Changeset.for_create(
                 :add,
                 %{kind: "crawl", address: "http://docs.example.com", memory_id: ctx.memory.id},
                 opts(ctx)
               )
               |> Ash.create()

      assert Exception.message(error) =~ "https://"
    end

    test "an address inside a private network, or a name that resolves to one, is refused as it is added",
         ctx do
      for kind <- ["feed", "crawl"],
          address <- [
            "https://inside.example.com/feed.xml",
            "https://192.168.1.1/feed",
            "https://127.0.0.1/",
            "https://169.254.169.254/latest/meta-data",
            "https://[::1]/"
          ] do
        assert {:error, error} =
                 KnowledgeSource
                 |> Ash.Changeset.for_create(
                   :add,
                   %{kind: kind, address: address, memory_id: ctx.memory.id},
                   opts(ctx)
                 )
                 |> Ash.create()

        assert Capture.sentence(error) == "The address points inside a private network.",
               "#{kind} #{address}: #{Exception.message(error)}"
      end

      assert [] = KnowledgeSource |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    end
  end

  defp page_results(%{results: results}), do: results
  defp page_results(results) when is_list(results), do: results
end
