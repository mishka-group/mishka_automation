# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.SearchTest do
  @moduledoc """
  The one door of search (`MishkaAutomation.Knowledge.search/3`, #232) on real notes, with no AI
  key: hits with citations, "Looked in", narrow first, folding; who finds what (another site, a
  workflow of another project, a personal note, a master); old and archived notes; the logs a
  search keeps; and its query count.
  """

  use MishkaAutomation.Test.Case, async: true
  doctest MishkaAutomation.Knowledge.Search

  require Ash.Query

  import MishkaAutomation.Test.Knowledge

  alias MishkaAutomation.{
    Knowledge,
    KnowledgeNote,
    KnowledgeNoteDay,
    KnowledgeRead,
    KnowledgeSearch
  }

  alias MishkaAutomation.Knowledge.{Reader, Search}

  setup :automation_site

  setup %{site: site} do
    {:ok, memory} = Knowledge.site_memory(site.id)
    %{memory: memory}
  end

  @refunds """
  # Refund policy

  Refunds take fourteen days from the day the desk hears of them.

  ## Who signs

  The desk signs a refund under one hundred; the owner signs the rest.
  """

  @draft %{
    "meta" => %{"name" => "Answers"},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "all", "name" => "All"}],
    "steps" => [
      %{
        "id" => "one",
        "group" => "all",
        "type" => "condition",
        "name" => "One",
        "settings" => %{"rules" => [%{"path" => "trigger.type", "op" => "not_empty"}]}
      }
    ]
  }

  defp run_of(ctx, project \\ nil) do
    project = project || ctx.project
    opts = [actor: ctx.admin, tenant: ctx.site.id]
    workflow = published_workflow!(%{project_id: project.id, draft: @draft}, opts)
    start_run!(%{workflow_id: workflow.id}, opts)
  end

  defp run_reader(run, actor, step \\ "one") do
    {:ok, reader} = Reader.for_run(run, step, actor)
    reader
  end

  test "notes that answer a question equally well stand in the order they were kept, whichever was indexed first",
       ctx do
    [first, second, third] =
      for title <- ["Parcels", "Letters", "Boxes"],
          do:
            note!(ctx.memory,
              title: title,
              text: "# #{title}\n\nThey leave in one day.",
              actor: ctx.admin
            )

    for note <- [third, first, second], do: indexed!(ctx.site, note)

    {:ok, %{hits: hits}} = Knowledge.search("how many days", ctx.admin)
    assert Enum.map(hits, & &1.note_id) == [first.id, second.id, third.id]
  end

  defp indexed!(site, note) do
    MishkaAutomation.KnowledgeItem
    |> Ash.Query.filter(note_id == ^note.id)
    |> Ash.read_one!(tenant: site.id, authorize?: false)
    |> Ash.Changeset.for_update(:index, %{}, tenant: site.id, authorize?: false)
    |> Ash.update!()
  end

  test "a note is found by its words with its citation, with no AI key", ctx do
    note = note!(ctx.memory, title: "Refunds", text: @refunds, actor: ctx.admin)
    index!(ctx.site)

    result = ctx.admin |> search("how long does a refund take?") |> assert_found(note, within: 1)

    assert result.mode == :words
    assert result.arms == ["words"]

    assert result.looked_in == %{
             step: 0,
             run: 0,
             workflow: 0,
             repository: 0,
             project: 0,
             site: 2,
             personal: 0
           }

    assert [
             %{
               title: "Refunds",
               source: "note",
               scope: :site,
               share: %{words: 1.0, meaning: +0.0}
             } = hit
           ] = result.hits

    assert hit.note_id == note.id
    assert hit.score > 0
    assert %{note_id: note_id, version: 1, piece: piece, passage: passage} = hit.cite
    assert note_id == note.id and is_integer(piece)
    assert passage =~ ~r/refund/i
  end

  test "a words-only hit holding under a third of the question's words is weak, kept in its place",
       ctx do
    refunds = note!(ctx.memory, title: "Refunds", text: @refunds, actor: ctx.admin)

    boxes =
      note!(ctx.memory,
        title: "Boxes",
        text: "Shipping boxes come in two sizes, see INV-7.",
        actor: ctx.admin
      )

    index!(ctx.site)

    assert [%{note_id: first, weak: false}, %{note_id: second, weak: true}] =
             search(ctx.admin, "refund take fourteen days desk shipping").hits

    assert {first, second} == {refunds.id, boxes.id}

    assert %{weak: false} =
             ctx.admin
             |> search("INV-7 refund take fourteen days desk")
             |> Map.fetch!(:hits)
             |> Enum.find(&(&1.note_id == boxes.id))
  end

  test "a hit of meaning that answers under half as well as a full one is a weak match", ctx do
    # The question is about 13 things and the note about one of them.
    others = for one <- ?a..?c, two <- ?a..?d, do: "zeb" <> <<one, two>>
    stub_embedder(ctx.site, [["refund", "repay"] | Enum.map(others, &[&1])])
    note!(ctx.memory, title: "Refunds", text: @refunds, actor: ctx.admin)
    index!(ctx.site)
    embed!(ctx.site)

    assert [%{weak: false, score: right}] = search(ctx.admin, "repay").hits

    assert [%{weak: true, score: wrong}] =
             search(ctx.admin, Enum.join(["repay" | others], " ")).hits

    assert right > 0.5 and wrong < 0.5
  end

  test "a note named what was asked comes before a narrower one that only says those words",
       ctx do
    said =
      note!(ctx.memory,
        title: "Refund answer",
        text: "The rules for comments and the rules for refunds are kept apart. Comments wait.",
        scope: :project,
        project_id: ctx.project.id,
        actor: ctx.admin
      )

    named =
      note!(ctx.memory,
        title: "Rules for comments",
        text: "Be kind. Links wait for a look.",
        actor: ctx.admin
      )

    index!(ctx.site)
    hits = search(ctx.admin, "rules for comments").hits

    assert Enum.map(hits, & &1.note_id) == [named.id, said.id]
    assert Enum.map(hits, & &1.found) == [%{held: 2, asked: 2}, %{held: 2, asked: 2}]

    assert [%{found: %{held: 1, asked: 3}} | _] =
             search(ctx.admin, "kind parcels tomorrow").hits
  end

  test "a hit shows the first lines of its piece, and hands on the whole piece when asked", ctx do
    filler = for n <- 1..12, do: "Refund case #{n} was looked at by the desk on its own day. "
    text = Enum.join(filler) <> "The refund code of the year is BLUE-42."
    note!(ctx.memory, title: "Refund cases", text: text, actor: ctx.admin)
    index!(ctx.site)

    assert [%{cite: %{passage: shown}, passages: [shown]}] =
             search(ctx.admin, "refund cases").hits

    assert String.length(shown) <= 301
    refute shown =~ "BLUE-42"

    assert [%{cite: %{passage: whole}, passages: [^shown]}] =
             search(ctx.admin, "refund cases", passage: Search.whole_piece()).hits

    assert whole =~ "BLUE-42"
  end

  test "the pieces of one note fold into one hit with its best passages", ctx do
    note = note!(ctx.memory, title: "Refunds", text: @refunds, actor: ctx.admin)
    index!(ctx.site)

    assert [%{passages: [_first, _second]} = hit] = search(ctx.admin, "refund desk").hits
    assert hit.note_id == note.id
  end

  test "a quoted phrase must be there as a phrase; only stop words and no words find nothing",
       ctx do
    note!(ctx.memory, title: "Days", text: "Refunds take fourteen days.", actor: ctx.admin)
    index!(ctx.site)

    assert [_hit] = search(ctx.admin, ~s("fourteen days")).hits
    assert [] = search(ctx.admin, ~s("days fourteen")).hits
    assert %{hits: [], looked_in: %{site: 0}} = search(ctx.admin, "the of and")
    assert %{hits: [], search_id: nil} = search(ctx.admin, "  ?! ")
  end

  test "a site person finds nothing of another site, and cannot name one", ctx do
    note!(ctx.memory, title: "Refunds", text: @refunds, actor: ctx.admin)
    index!(ctx.site)

    other = create_site!()
    stranger = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    assert search(stranger, "refund").hits == []

    assert {:error, "You can search only your own site."} =
             Reader.new(stranger, site_id: ctx.site.id)
  end

  test "a master finds on the site it names and never across sites", ctx do
    here = note!(ctx.memory, title: "Here", text: "Refunds take fourteen days.", actor: ctx.admin)
    other = create_site!()
    {:ok, other_memory} = Knowledge.site_memory(other.id)
    there = note!(other_memory, title: "There", text: "Refunds take thirty days.")
    index!(ctx.site)

    master = create_user_with_permissions!(["*"], site_id: nil)
    assert {:error, "Name the site to search."} = Reader.new(master)

    master |> search("refunds", site_id: ctx.site.id) |> assert_found(here) |> refute_found(there)
    master |> search("refunds", site_id: other.id) |> assert_found(there) |> refute_found(here)
  end

  test "a workflow of another project finds none of this project's notes, and the site's still",
       ctx do
    project_note =
      note!(ctx.memory,
        title: "Plan",
        text: "Refunds take fourteen days.",
        scope: :project,
        project_id: ctx.project.id,
        actor: ctx.admin
      )

    site_note =
      note!(ctx.memory, title: "Site", text: "Refunds are paid by hand.", actor: ctx.admin)

    index!(ctx.site)

    other_project = create_project!([name: "Other"], actor: ctx.admin, tenant: ctx.site.id)
    reader = run_reader(run_of(ctx, other_project), ctx.admin)

    reader |> search("refunds") |> refute_found(project_note) |> assert_found(site_note)
    ctx |> run_of() |> run_reader(ctx.admin) |> search("refunds") |> assert_found(project_note)
  end

  test "a run reads its scopes out to the widest, and its own notes come first", ctx do
    run = run_of(ctx)
    run = Ash.load!(run, :workflow, authorize?: false, tenant: ctx.site.id)

    workflow_note =
      note!(ctx.memory,
        title: "For this workflow",
        text: "Refunds take fourteen days.",
        scope: :workflow,
        workflow_id: run.workflow_id,
        actor: ctx.admin
      )

    site_note =
      note!(ctx.memory,
        title: "For the site",
        text: "Refunds take fourteen days.",
        actor: ctx.admin
      )

    index!(ctx.site)
    reader = run_reader(run, ctx.admin)

    result = search(reader, "refunds fourteen days")
    assert [first, _second] = result.hits
    assert first.note_id == workflow_note.id
    assert result.looked_in.workflow == 1 and result.looked_in.site == 1

    reader
    |> search("refunds", widest: :project)
    |> assert_found(workflow_note)
    |> refute_found(site_note)
  end

  test "a personal note is found only by its owner's own searches, never by a run", ctx do
    owner = reader(ctx.site, permissions: ["admin:dashboard:automation:knowledge:write"])
    mine = note!(nil, title: "Mine", text: "Refunds of my own shop take a week.", actor: owner)

    in_site =
      note!(ctx.memory,
        title: "Mine too",
        text: "Refunds of my own shop are paid by hand.",
        scope: :personal,
        actor: owner
      )

    index!(ctx.site)

    owner |> search("refunds") |> assert_found(mine) |> assert_found(in_site)
    ctx.admin |> search("refunds") |> refute_found(mine) |> refute_found(in_site)

    run = run_of(ctx)

    for actor <- [owner, ctx.admin] do
      result = run |> run_reader(actor) |> search("refunds") |> refute_found(mine)
      refute_found(result, in_site)
      assert result.looked_in.personal == 0
    end
  end

  test "an old or archived note is not found, and a run's past read still shows it", ctx do
    note = note!(ctx.memory, title: "Refunds", text: @refunds, actor: ctx.admin)
    index!(ctx.site)
    run = run_of(ctx)
    reader = run_reader(run, ctx.admin)
    reader |> search("refund") |> assert_found(note)

    note
    |> Ash.Changeset.for_destroy(:archive, %{}, actor: ctx.admin, tenant: ctx.site.id)
    |> Ash.destroy!()

    reader |> search("refund") |> refute_found(note)

    assert [%{title: "Refunds", version_number: 1, outcome: :read, note_id: note_id}] =
             MishkaAutomation.run_knowledge_reads!(run.id, actor: ctx.admin, tenant: ctx.site.id)

    assert note_id == note.id

    old = note!(ctx.memory, title: "Old", text: "Refunds were slower once.", actor: ctx.admin)
    index!(ctx.site)
    Ash.Seed.update!(old, %{ends_at: DateTime.add(DateTime.utc_now(), -60)})
    AshOban.Test.schedule_and_run_triggers({KnowledgeNote, :mark_old})
    reader |> search("refunds") |> refute_found(old)
  end

  test "a piece left behind by an item that is no longer fresh is never found", ctx do
    note = note!(ctx.memory, title: "Refunds", text: @refunds, actor: ctx.admin)
    index!(ctx.site)
    ctx.admin |> search("refund") |> assert_found(note)

    for state <- [:gone, :stale, :failed, :skipped] do
      note |> item() |> Ash.Seed.update!(%{state: state})
      assert [_ | _] = pieces(note), "the pieces stay, as an orphan row would"
      ctx.admin |> search("refund") |> refute_found(note)
    end
  end

  test "the memories a caller picks narrow the search to them", ctx do
    shelf = memory!(ctx.site, name: "Shelf", actor: ctx.admin)

    on_shelf =
      note!(shelf, title: "On the shelf", text: "Refunds take fourteen days.", actor: ctx.admin)

    elsewhere =
      note!(ctx.memory, title: "Elsewhere", text: "Refunds take fourteen days.", actor: ctx.admin)

    index!(ctx.site)

    ctx.admin
    |> search("refunds", memories: [shelf.id])
    |> assert_found(on_shelf)
    |> refute_found(elsewhere)

    assert search(ctx.admin, "refunds", memories: [Ecto.UUID.generate()]).hits == []
  end

  test "a search keeps its log, the notes' finds of the day and, for a run, what the step read",
       ctx do
    note = note!(ctx.memory, title: "Refunds", text: @refunds, actor: ctx.admin)
    index!(ctx.site)
    ref = watch_telemetry([Search.span_event() ++ [:stop]])

    run = run_of(ctx)
    result = run |> run_reader(ctx.admin) |> search("refund")
    search(ctx.admin, "refund")

    assert_received {_stop, ^ref, %{hits: 1, arms: 1, dropped: 0, duration: _},
                     %{mode: :words, caller: :step}}

    assert_received {_stop, ^ref, %{hits: 1}, %{caller: :page, site_id: site_id} = metadata}
    assert site_id == ctx.site.id
    refute inspect(metadata) =~ "refund"

    assert %{
             question: "refund",
             caller: :step,
             hits: 1,
             mode: :words,
             run_id: run_id,
             step_id: "one"
           } =
             Ash.get!(KnowledgeSearch, result.search_id, actor: ctx.admin, tenant: ctx.site.id)

    assert run_id == run.id

    assert [%{finds: 2}] =
             MishkaAutomation.note_days!(note.id, actor: ctx.admin, tenant: ctx.site.id)

    assert [%{step_id: "one", place: _place}] =
             MishkaAutomation.run_knowledge_reads!(run.id, actor: ctx.admin, tenant: ctx.site.id)

    assert Ash.count!(KnowledgeNoteDay, tenant: ctx.site.id, authorize?: false) == 1
  end

  test "a person reads their own searches; another person of the site reads none", ctx do
    person = reader(ctx.site)
    search(person, "refund")
    assert [_search] = Ash.read!(KnowledgeSearch, actor: person, tenant: ctx.site.id)
    assert Ash.read!(KnowledgeSearch, actor: reader(ctx.site), tenant: ctx.site.id) == []
    assert [_search] = Ash.read!(KnowledgeSearch, actor: ctx.admin, tenant: ctx.site.id)
    assert Ash.read!(KnowledgeRead, actor: person, tenant: ctx.site.id) == []
  end

  describe "the search's queries, as its moduledoc names them" do
    defp search_queries(fun) do
      {_result, queries} = queries(fun)
      Enum.reject(queries, &is_nil/1)
    end

    test "a page's search: the words arm's rank and read, the hits' items, the log and the finds",
         ctx do
      note!(ctx.memory, title: "Refunds", text: @refunds, actor: ctx.admin)
      index!(ctx.site)
      {:ok, reader} = Reader.new(ctx.admin)

      assert search_queries(fn -> Knowledge.search("refund", reader) end) == [
               "mishka_automation_knowledge_pieces",
               "mishka_automation_knowledge_pieces",
               "mishka_automation_knowledge_items",
               "mishka_automation_knowledge_searches",
               "mishka_automation_knowledge_note_days"
             ]
    end

    test "a run's search adds what the step read; a question with no word makes none", ctx do
      note!(ctx.memory, title: "Refunds", text: @refunds, actor: ctx.admin)
      index!(ctx.site)
      reader = ctx |> run_of() |> run_reader(ctx.admin)

      assert length(search_queries(fn -> Knowledge.search("refund", reader) end)) == 6
      assert search_queries(fn -> Knowledge.search("?!", reader) end) == []
    end

    test "a hybrid search adds the meaning arm's rank and read, and asks the question once",
         ctx do
      stub_embedder(ctx.site, [["refund", "money back"]])
      note!(ctx.memory, title: "Refunds", text: @refunds, actor: ctx.admin)
      index!(ctx.site)
      embed!(ctx.site)
      {:ok, reader} = Reader.new(ctx.admin)
      Knowledge.search("refund", reader)

      assert search_queries(fn -> Knowledge.search("refund", reader) end) == [
               "mishka_automation_knowledge_pieces",
               "mishka_automation_knowledge_pieces",
               "mishka_automation_knowledge_vectors",
               "mishka_automation_knowledge_pieces",
               "mishka_automation_knowledge_items",
               "mishka_automation_knowledge_searches",
               "mishka_automation_knowledge_note_days"
             ]
    end
  end
end
