# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.SweepTest do
  @moduledoc """
  The sweep of a linked memory reads what changed, not everything (#245): a source of 10,000
  entries (`MishkaAutomation.Test.KnowledgeShelf.ShelfEntry`), one edited, one deleted and one
  locked, each with its event missed. Every fifteen minutes the sweep reads only the records whose
  `updated` moved since its cursor; once a day it reads them all and finds the deleted one; a
  record locked with no write of its own is never found by a reader its lock does not open for,
  before and after either sweep. The number of records each read answers is measured on the
  sweep's telemetry. A source with no `updated` is read in full every time, and the memory form
  says so.
  """

  # `plug_in/2` rebuilds a global event, and the taps are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge

  require Ash.Query

  alias MishkaAutomation.Knowledge.{Follow, MemoryForm, Source}
  alias MishkaAutomation.{KnowledgeItem, KnowledgeMemory, Repo}
  alias MishkaAutomation.Test.KnowledgeShelf
  alias MishkaAutomation.Test.KnowledgeShelf.{ShelfEntry, ShelfPage}
  alias MishkaAutomation.Triggers.Taps

  @moduletag :capture_log
  @entries 10_000

  setup :automation_site

  setup %{site: site} do
    plug_in(Source.event(), KnowledgeShelf.EntrySources)
    on_exit(fn -> Taps.put(site.id, %{}) end)
    :ok
  end

  defp entry!(site, attrs) do
    ShelfEntry
    |> Ash.Changeset.for_create(
      :write,
      Map.merge(%{site_id: site.id, updated_at: hour_ago()}, attrs),
      tenant: site.id,
      authorize?: false
    )
    |> Ash.create!()
  end

  defp hour_ago, do: DateTime.add(DateTime.utc_now(), -3600, :second)

  # The 9,997 other entries, written in one bulk create (no event), and their items written
  # fresh in one statement, as a source indexed long ago.
  defp filler!(site, memory, count) do
    %Ash.BulkResult{status: :success, records: entries} =
      1..count
      |> Enum.map(
        &%{site_id: site.id, title: "Entry #{&1}", body: "filler", updated_at: hour_ago()}
      )
      |> Ash.bulk_create(ShelfEntry, :write,
        tenant: site.id,
        authorize?: false,
        return_records?: true,
        batch_size: 1_000
      )

    Repo.query!(
      """
      INSERT INTO mishka_automation_knowledge_items
        (id, site_id, memory_id, source, record_id, state, indexed_at, inserted_at, updated_at)
      SELECT gen_random_uuid(), $1, $2, 'test.shelf_entries', record_id, 'fresh', now(), now(), now()
      FROM unnest($3::uuid[]) AS record_id
      """,
      [
        Ecto.UUID.dump!(site.id),
        Ecto.UUID.dump!(memory.id),
        Enum.map(entries, &Ecto.UUID.dump!(&1.id))
      ]
    )
  end

  defp swept(site, ref) do
    marked = sweep!(site)
    assert_receive {[_, _, :swept], ^ref, measures, %{sweep: sweep}}
    {sweep, measures, marked}
  end

  defp back(memory, hours) do
    memory
    |> Ash.Changeset.for_update(
      :swept,
      %{full_swept_at: DateTime.add(DateTime.utc_now(), -hours * 3600, :second)},
      tenant: memory.site_id,
      authorize?: false
    )
    |> Ash.update!()
  end

  defp item(memory, record) do
    KnowledgeItem
    |> Ash.Query.filter(memory_id == ^memory.id and record_id == ^record.id)
    |> Ash.read_one!(tenant: memory.site_id, authorize?: false)
  end

  test "10,000 entries: the 15-minute sweep reads only the changed one, the daily one finds the deleted one, a locked one never reaches a reader it does not open for",
       %{site: site, admin: admin} do
    reader = reader(site)
    member = reader(site, permissions: ["admin:dashboard:automation:knowledge", "members:*"])

    edited = entry!(site, %{title: "Returns", body: "Returns are taken by post."})
    deleted = entry!(site, %{title: "Gift cards", body: "Gift cards never expire."})
    locked = entry!(site, %{title: "Wholesale", body: "Wholesale prices for partners."})
    memory = linked_memory!(site, "test.shelf_entries", actor: admin)
    filler!(site, memory, @entries - 3)

    ref = watch_telemetry([Follow.swept_event()])

    # The first sweep has no cursor: it reads all 10,000 and follows the three it had not seen.
    assert {:full, %{read: @entries, followed: 3}, 3} = swept(site, ref)
    reader |> search("post") |> assert_found(edited)
    reader |> search("wholesale") |> assert_found(locked)

    # Three writes whose events are missed: an edit, a delete, and a lock that keeps `updated_at`.
    {_entry, _notifications} =
      edited
      |> Ash.Changeset.for_update(:edit, %{body: "Returns are taken at the desk."},
        tenant: site.id,
        authorize?: false
      )
      |> Ash.update!(return_notifications?: true)

    {:ok, _notifications} =
      Ash.destroy(deleted, tenant: site.id, authorize?: false, return_notifications?: true)

    {relocked, _notifications} =
      locked
      |> Ash.Changeset.for_update(:relock, %{permissions: ["members:read"]},
        tenant: site.id,
        authorize?: false
      )
      |> Ash.update!(return_notifications?: true)

    assert relocked.updated_at == locked.updated_at
    reader |> search("wholesale") |> refute_found(locked)
    member |> search("wholesale") |> assert_found(locked)

    # Fifteen minutes later: one record read of 10,000, the edited one.
    assert {:changed, %{read: 1, followed: 1}, 1} = swept(site, ref)
    reader |> search("desk") |> assert_found(edited)
    reader |> search("post") |> refute_found(edited)
    reader |> search("gift") |> refute_found(deleted)
    reader |> search("wholesale") |> refute_found(locked)
    assert %{state: :fresh} = item(memory, deleted)

    # 23 hours after the last full read the sweep still reads what changed: the edit again, as it
    # falls in the cursor's five minutes of overlap, and it is not followed twice.
    memory |> back(23)
    assert {:changed, %{read: 1, followed: 0}, 0} = swept(site, ref)

    # A day after it, the sweep reads them all and finds the deleted one gone.
    memory |> back(24)
    assert {:full, %{read: 9_999, followed: 1}, 1} = swept(site, ref)
    assert %{state: :gone, pieces_count: 0} = item(memory, deleted)
    reader |> search("gift") |> refute_found(deleted)
    reader |> search("wholesale") |> refute_found(locked) |> refute_leaks(reader)
    member |> search("wholesale") |> assert_found(locked)

    # And the next one reads what changed again.
    assert {:changed, %{read: 1, followed: 0}, 0} = swept(site, ref)
  end

  test "the cursor's update tells nobody and keeps the memory's own updated_at",
       %{site: site, admin: admin} do
    memory = linked_memory!(site, "test.shelf_entries", actor: admin)

    Phoenix.PubSub.subscribe(
      MishkaCmsCore.PubSub,
      "automation:knowledge_memory:#{site.id}:changed"
    )

    sweep!(site)

    assert %{swept_at: %DateTime{} = swept_at, full_swept_at: swept_at, updated_at: updated_at} =
             KnowledgeMemory
             |> Ash.Query.filter(id == ^memory.id)
             |> Ash.read_one!(tenant: site.id, authorize?: false)

    assert updated_at == memory.updated_at
    refute_received %Phoenix.Socket.Broadcast{}
  end

  test "a source with no updated is read in full by every sweep, and the memory form says so",
       %{site: site, admin: admin} do
    ShelfPage
    |> Ash.Changeset.for_create(
      :write,
      %{site_id: site.id, slug: "refunds", title: "Refunds", body: "<p>Fourteen days.</p>"},
      tenant: site.id,
      authorize?: false
    )
    |> Ash.create!()

    linked_memory!(site, "test.shelf_unstamped", actor: admin)
    ref = watch_telemetry([Follow.swept_event()])

    assert {:full, %{read: 1, followed: 1}, 1} = swept(site, ref)
    assert {:full, %{read: 1, followed: 0}, 0} = swept(site, ref)

    options = Map.new(MemoryForm.system_options(), fn {label, key} -> {key, label} end)
    assert options["test.shelf_unstamped"] =~ "every check reads all of them"
    refute options["test.shelf_entries"] =~ "every check reads all of them"
  end

  test "a source's full_sweep_hours must be a whole number of hours" do
    facts = KnowledgeShelf.entry_sources([]) |> Enum.find(&(&1.key == "test.shelf_entries"))

    assert {:ok, %{source: %{full_sweep_hours: 24}}} = Source.check(facts, nil)
    assert {:error, _reason} = Source.check(%{facts | full_sweep_hours: 0}, nil)
  end
end
