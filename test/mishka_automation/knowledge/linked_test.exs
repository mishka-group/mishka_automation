# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.LinkedTest do
  @moduledoc """
  Linked sources (#239): an extension's records are searched where they are, as the reader. A
  plain map on `"knowledge:sources"` makes a memory system; its records are indexed through the
  source's read (a draft never), followed by their events and by the sweep, and every answer is
  read again through the source's read as the reader, so a record whose policy refuses the reader
  is never answered, even when its reach tag is wrong on purpose, and the next best refill the
  answer. The test extension is `MishkaAutomation.Test.KnowledgeShelf`.
  """

  # `plug_in/2` rebuilds a global event, and the taps are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge

  require Ash.Query

  alias MishkaAutomation.Knowledge.{Follow, Reader, Source, Systems}
  alias MishkaAutomation.{KnowledgeItem, KnowledgeRead}
  alias MishkaAutomation.Resources.Changes.KnowledgeNoteItem
  alias MishkaAutomation.Test.KnowledgeShelf
  alias MishkaAutomation.Test.KnowledgeShelf.ShelfPage
  alias MishkaAutomation.Triggers.Taps

  @moduletag :capture_log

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

  setup :automation_site

  setup %{site: site} do
    plug_in(Source.event(), KnowledgeShelf.Sources)
    on_exit(fn -> Taps.put(site.id, %{}) end)
    %{reader: reader(site)}
  end

  defp page!(site, attrs) do
    ShelfPage
    |> Ash.Changeset.for_create(
      :write,
      Map.merge(%{site_id: site.id, slug: "p#{System.unique_integer([:positive])}"}, attrs),
      tenant: site.id,
      authorize?: false
    )
    |> Ash.create!()
  end

  defp edit!(page, attrs, opts \\ []) do
    page
    |> Ash.Changeset.for_update(:edit, attrs, tenant: page.site_id, authorize?: false)
    |> Ash.update!(opts)
  end

  defp items(memory) do
    KnowledgeItem
    |> Ash.Query.filter(memory_id == ^memory.id)
    |> Ash.read!(tenant: memory.site_id, authorize?: false)
  end

  test "a record that looks private is held back until who manages the memories indexes it anyway",
       ctx do
    page!(ctx.site, %{title: "Lantern desk", lead: "<p>Call +971 4 123 4567.</p>"})
    memory = linked_memory!(ctx.site, "test.shelf", actor: ctx.admin)
    sweep!(ctx.site)

    assert [%{state: :failed, private: [:phone]} = item] = items(memory)
    assert %{hits: []} = search(ctx.reader, "lantern")

    assert {:error, _refused} =
             MishkaAutomation.Scope.update(item, :index_anyway, %{}, ctx.reader)

    assert {:ok, _item} = MishkaAutomation.Scope.update(item, :index_anyway, %{}, ctx.admin)
    index!(ctx.site)
    assert %{hits: [_page]} = search(ctx.reader, "lantern")
  end

  describe "a source" do
    test "a map becomes a memory system; one that does not meet the contract is dropped with its reason" do
      ref = watch_telemetry([MishkaAutomation.Knowledge.Parser.dropped_event()])
      broken = %{key: "test.broken", label: "Broken", summary: "No such field", mode: :linked}

      plug_in(Source.event(), __MODULE__.Broken, %{priority: 10})

      Process.put(:broken_source, [
        broken,
        Map.merge(broken, %{
          key: "test.no_field",
          resource: ShelfPage,
          read: :published,
          title: :nope,
          text: [:body]
        })
      ])

      keys = Enum.map(Source.linked(), & &1.source.key)
      assert "test.shelf" in keys and "test.shelf_loose" in keys
      refute "test.broken" in keys or "test.no_field" in keys
      assert Systems.linked?("test.shelf") and not Systems.linked?("built_in")

      assert %{label: "Shelf pages", store: "Published pages, read only"} =
               Systems.get("test.shelf")

      assert_receive {_event, ^ref, %{count: 1}, %{what: :source, key: "test.broken"}}

      assert_receive {_event, ^ref, %{count: 1},
                      %{what: :source, key: "test.no_field", reason: reason}}

      assert reason =~ ":nope"
    end

    test "a memory takes only a system an installed plugin answers, and a linked one keeps no notes",
         %{site: site, admin: admin} do
      assert_raise Ash.Error.Invalid, ~r/No installed plugin keeps memories this way/, fn ->
        memory!(site, system: "test.nobody", name: "Nobody", actor: admin)
      end

      memory = linked_memory!(site, "test.shelf", actor: admin)

      assert_raise Ash.Error.Invalid, ~r/keeps no notes/, fn ->
        note!(memory, title: "A note", text: "It cannot be kept here.", actor: admin)
      end
    end
  end

  describe "search, as the reader" do
    test "a published page is found and cited; a draft never; an owned page only by its owner",
         %{site: site, admin: admin, reader: reader} do
      owner = reader(site)
      open = page!(site, %{title: "Refunds", lead: "<p>Refunds take fourteen days.</p>"})
      draft = page!(site, %{title: "Refund draft", body: "<p>refunds soon</p>", published: false})

      owned =
        page!(site, %{title: "Refund notes", body: "<p>My refunds list.</p>", owner_id: owner.id})

      page!(site, %{title: "Shipping", body: "<p>Parcels leave on Monday.</p>"})
      memory = linked_memory!(site, "test.shelf", actor: admin)
      assert sweep!(site) == 3
      assert Enum.all?(items(memory), &(&1.state == :fresh))

      found =
        reader
        |> search("refunds")
        |> assert_found(open)
        |> refute_found(draft)
        |> refute_found(owned)

      refute_leaks(found, reader)

      assert [%{source: "test.shelf", cite: %{address: "/shelf/" <> _slug, record_id: id}}] =
               found.hits

      assert id == open.id

      owner
      |> search("refunds")
      |> assert_found(open)
      |> assert_found(owned)
      |> refute_leaks(owner)

      admin |> search("refunds") |> assert_found(open) |> refute_found(owned)
    end

    test "a page whose tag is wrong on purpose is still never answered, and the next best refill the answer",
         %{site: site, admin: admin, reader: reader} do
      owner = reader(site)

      page!(site, %{
        title: "Refund refunds refunds",
        body: "<p>refunds refunds</p>",
        owner_id: owner.id
      })

      open = page!(site, %{title: "Refunds", body: "<p>Refunds take fourteen days.</p>"})
      loose = linked_memory!(site, "test.shelf_loose", name: "Loose", actor: admin)
      sweep!(site)

      ref = watch_telemetry([Source.refused_event()])

      found = search(reader, "refunds", memories: [loose.id], limit: 1)
      assert [%{record_id: id}] = found.hits
      assert id == open.id
      assert found.dropped == 1
      refute_leaks(found, reader)
      assert_receive {_event, ^ref, %{count: 1}, %{source: "test.shelf_loose"}}
    end

    test "a run's step that was refused a page keeps a Not allowed read with no title",
         %{site: site, admin: admin, reader: reader, project: project} do
      owner = reader(site)
      page!(site, %{title: "Refund secret", body: "<p>refunds</p>", owner_id: owner.id})
      loose = linked_memory!(site, "test.shelf_loose", name: "Loose", actor: admin)
      sweep!(site)

      opts = [actor: admin, tenant: site.id]
      workflow = published_workflow!(%{project_id: project.id, draft: @draft}, opts)
      run = start_run!(%{workflow_id: workflow.id}, opts)
      {:ok, step_reader} = Reader.for_run(run, "one", reader)

      found = search(step_reader, "refunds", memories: [loose.id])
      assert found.hits == [] and found.dropped == 1

      assert [%{outcome: :not_allowed, title: nil}] =
               KnowledgeRead
               |> Ash.Query.filter(run_id == ^run.id)
               |> Ash.read!(tenant: site.id, authorize?: false)
    end

    test "a master names the site; another site's page is never found",
         %{site: site, admin: admin} do
      other = create_site!()

      other_admin =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      page!(other, %{title: "Refunds elsewhere", body: "<p>refunds there</p>"})
      mine = page!(site, %{title: "Refunds here", body: "<p>refunds here</p>"})
      linked_memory!(other, "test.shelf", actor: other_admin)
      linked_memory!(site, "test.shelf", actor: admin)
      sweep!(site)
      sweep!(other)

      master = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: nil)
      assert {:error, "Name the site to search."} = Reader.new(master)

      found = search(master, "refunds", site_id: site.id)
      assert [%{record_id: id}] = found.hits
      assert id == mine.id
      admin |> search("refunds") |> assert_found(mine) |> refute_leaks(admin)
    end

    test "a lock read from a calculation tags the page, so only a reader it opens for meets it",
         %{site: site, admin: admin, reader: reader} do
      locked =
        page!(site, %{
          title: "Refunds for members",
          body: "<p>Members get their refunds first.</p>",
          permissions: ["members:read"]
        })

      memory = linked_memory!(site, "test.shelf_locks", name: "Locked", actor: admin)
      sweep!(site)

      assert [%{reach: reach}] = items(memory)
      assert Enum.sort(reach) == Enum.sort(Source.lock_reach(["members:read"]))

      member =
        reader(site, permissions: ["admin:dashboard:automation:knowledge", "members:*"])

      reader |> search("refunds", memories: [memory.id]) |> refute_found(locked)
      member |> search("refunds", memories: [memory.id]) |> assert_found(locked)
    end
  end

  describe "a text read from a calculation" do
    test "is loaded with the record, so its words are found", %{site: site, admin: admin} do
      page = page!(site, %{title: "Shipping", lead: "Parcels leave", body: "on every weekday"})
      memory = linked_memory!(site, "test.shelf_words", name: "Worded", actor: admin)
      sweep!(site)

      assert [%{state: :fresh}] = items(memory)
      admin |> search("weekday", memories: [memory.id]) |> assert_found(page)
    end
  end

  describe "freshness" do
    setup %{site: site, admin: admin} do
      memory = linked_memory!(site, "test.shelf", actor: admin)
      :sys.get_state(Taps)
      %{memory: memory}
    end

    test "the site listens on the source's events while it has a linked memory", %{site: site} do
      assert Map.has_key?(Taps.listened(site.id), Follow.key("test.shelf"))
      assert Taps.tapped?("automation:shelf_page:after_save")
      assert "automation:shelf_page:after_destroy" in Follow.covers(Follow.key("test.shelf"))
    end

    test "an edit is found after its event and the old text is not; a page taken down is gone",
         %{site: site, reader: reader, memory: memory} do
      ref =
        watch_telemetry([KnowledgeNoteItem.stale_event(), KnowledgeNoteItem.gone_event()])

      page = page!(site, %{title: "Shipping", body: "<p>Parcels leave on Mondays.</p>"})
      assert_receive {[_, _, :item, :stale], ^ref, _measures, %{memory_id: memory_id}}
      assert memory_id == memory.id
      index!(site)
      reader |> search("mondays") |> assert_found(page)

      edit!(page, %{body: "<p>Parcels leave on Fridays.</p>"})
      assert_receive {[_, _, :item, :stale], ^ref, _measures, _meta}
      index!(site)
      reader |> search("fridays") |> assert_found(page)
      reader |> search("mondays") |> refute_found(page)

      Ash.destroy!(page, tenant: site.id, authorize?: false)
      assert_receive {[_, _, :item, :stale], ^ref, _measures, _meta}
      index!(site)
      assert_receive {[_, _, :item, :gone], ^ref, _measures, %{source: "test.shelf"}}
      reader |> search("fridays") |> refute_found(page)
      assert [%{state: :gone, pieces_count: 0}] = items(memory)
    end

    test "a missed event is repaired by the sweep", %{site: site, reader: reader, memory: memory} do
      ref = watch_telemetry([KnowledgeNoteItem.stale_event()])
      page = page!(site, %{title: "Returns", body: "<p>Returns by post.</p>"})
      assert_receive {[_, _, :item, :stale], ^ref, _measures, _meta}
      index!(site)

      {_page, _notifications} =
        edit!(page, %{body: "<p>Returns at the desk.</p>"}, return_notifications?: true)

      reader |> search("desk") |> refute_found(page)
      assert sweep!(site) == 1
      reader |> search("desk") |> assert_found(page)
      assert sweep!(site) == 0
      assert [%{state: :fresh}] = items(memory)
    end
  end

  defmodule Broken do
    @moduledoc false
    def call(%{maps: maps} = data),
      do: {:reply, %{data | maps: maps ++ Process.get(:broken_source, [])}}
  end
end
