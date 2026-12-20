# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.IndexTest do
  @moduledoc """
  The index job (`MishkaAutomation.Knowledge.Index`, #231) on real notes: a saved note is found
  in pieces, an edit of one paragraph rewrites one piece, a second run writes nothing, an old or
  archived note leaves search in its own transaction, a private one waits for a person, Try
  again and Skip work the CMS's way, the pieces are read by the note's own readers, and the job
  makes the queries its moduledoc names.
  """

  use MishkaAutomation.Test.Case, async: true

  import MishkaAutomation.Test.Knowledge

  require Ash.Query

  alias MishkaAutomation.{Knowledge, KnowledgeItem, KnowledgeNote, KnowledgePiece}
  alias MishkaAutomation.Knowledge.Index
  alias MishkaAutomation.Resources.Changes.KnowledgeNoteItem

  setup :automation_site

  setup %{site: site} do
    {:ok, memory} = Knowledge.site_memory(site.id)
    %{memory: memory}
  end

  @text """
  # Refund policy

  Refunds take fourteen days from the day the desk hears of them.

  ## Who signs

  The desk signs a refund under one hundred; the owner signs the rest.

  ## Late refunds

  A refund later than thirty days is paid by hand, with a note to the buyer.
  """

  defp note(ctx, text \\ @text, opts \\ []),
    do: note!(ctx.memory, Keyword.merge([title: "Refunds", text: text, actor: ctx.admin], opts))

  defp edit!(note, ctx, text) do
    note
    |> Ash.Changeset.for_update(:edit, %{text: text}, actor: ctx.admin, tenant: ctx.site.id)
    |> Ash.update!()
  end

  defp watch_index, do: watch_telemetry([Index.span_event() ++ [:stop]])

  defp indexed(ref) do
    assert_received {[:mishka_cms, :automation_knowledge, :index, :stop], ^ref, measurements,
                     metadata}

    Map.merge(measurements, metadata)
  end

  test "a saved note is found in pieces once its job ran, each with its heading path", ctx do
    note = note(ctx)
    assert %{state: :stale, version_number: 1} = item(note)
    assert pieces(note) == []

    ref = watch_index()
    assert %{success: 1, failure: 0} = index!(ctx.site)

    assert %{outcome: :indexed, written: 3, kept: 0, dropped: 0, site_id: site_id, source: "note"} =
             indexed(ref)

    assert site_id == ctx.site.id

    assert %{state: :fresh, pieces_count: 3, language: "en", summary: summary, content_hash: hash} =
             item(note)

    assert summary =~ "Refunds take fourteen days"
    assert byte_size(hash) == 64

    assert [first, second, third] = pieces(note)
    assert {first.place, second.place, third.place} == {0, 1, 2}
    assert first.heading_path == ["Refund policy"]
    assert second.heading_path == ["Refund policy", "Who signs"]
    assert third.text =~ "paid by hand"
    assert first.title == "Refunds" and first.search_config == "english"
    assert first.memory_id == ctx.memory.id and first.scope == :site

    assert [%{text: text}] =
             KnowledgePiece
             |> Ash.Query.filter(
               fragment("? @@ websearch_to_tsquery('english', ?)", search, "signing")
             )
             |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    assert text =~ "The desk signs"
  end

  test "an edit of one paragraph rewrites one piece; the others keep their rows", ctx do
    note = note(ctx)
    index!(ctx.site)
    before = pieces(note)

    edit!(note, ctx, String.replace(@text, "one hundred", "two hundred"))
    assert %{state: :stale, version_number: 2} = item(note)

    ref = watch_index()
    index!(ctx.site)
    assert %{outcome: :indexed, written: 1, kept: 2, dropped: 1} = indexed(ref)

    after_edit = pieces(note)

    assert Enum.map(after_edit, & &1.id)
           |> Enum.reject(&(&1 in Enum.map(before, fn p -> p.id end)))
           |> length() == 1

    assert Enum.at(after_edit, 0).id == Enum.at(before, 0).id
    assert Enum.at(after_edit, 2).id == Enum.at(before, 2).id
    assert Enum.at(after_edit, 1).text =~ "two hundred"
  end

  test "a paragraph added in front moves the kept pieces to their new places", ctx do
    note = note(ctx, "First.\n\n## Two\n\nSecond.")
    index!(ctx.site)
    [one, two] = pieces(note)

    edit!(note, ctx, "Zero.\n\n## Before\n\nNew.\n\n## Again\n\nFirst.\n\n## Two\n\nSecond.")
    index!(ctx.site)

    assert [_zero, _new, %{text: "First."}, moved] = after_edit = pieces(note)
    assert Enum.map(after_edit, & &1.place) == [0, 1, 2, 3]
    assert moved.id == two.id

    refute Enum.any?(after_edit, &(&1.id == one.id)),
           "the first piece's heading path changed, so it is new"
  end

  test "the same job twice writes nothing", ctx do
    note = note(ctx)
    index!(ctx.site)
    ids = Enum.map(pieces(note), & &1.id)

    item = item(note)
    Ash.Seed.update!(item, %{state: :stale})
    AshOban.run_trigger(item, :index, tenant: ctx.site.id)

    ref = watch_index()
    assert %{success: 1} = index!(ctx.site)
    assert %{outcome: :indexed, written: 0, kept: 3, dropped: 0} = indexed(ref)
    assert Enum.map(pieces(note), & &1.id) == ids

    assert %{success: 0, failure: 0} = index!(ctx.site), "a fresh item has no job"
  end

  test "marking a note old takes its pieces out in the same transaction; an edit brings them back",
       ctx do
    ref = watch_telemetry([KnowledgeNoteItem.gone_event()])
    old = note(ctx)
    index!(ctx.site)
    assert length(pieces(old)) == 3

    Ash.Seed.update!(old, %{ends_at: DateTime.add(DateTime.utc_now(), -60)})
    AshOban.Test.schedule_and_run_triggers({KnowledgeNote, :mark_old})
    old = Ash.get!(KnowledgeNote, old.id, tenant: ctx.site.id, authorize?: false)
    assert old.state == :old
    assert pieces(old) == []
    assert %{state: :gone, pieces_count: 0} = item(old)
    assert_received {_gone, ^ref, %{count: 1}, %{source: "note"}}

    edit!(old, ctx, "Back again, fresh.")
    index!(ctx.site)
    assert [%{text: "Back again, fresh."}] = pieces(old)
  end

  test "archiving a note takes its pieces out in the same transaction", ctx do
    archived = note(ctx, "Another note.\n\nWith its words.", title: "Other")
    index!(ctx.site)
    assert [_piece] = pieces(archived)

    archived
    |> Ash.Changeset.for_destroy(:archive, %{}, actor: ctx.admin, tenant: ctx.site.id)
    |> Ash.destroy!()

    assert pieces(archived) == []
    assert %{state: :gone} = item(archived)
  end

  test "a note that waits for a person has no pieces until it is approved", ctx do
    memory = memory!(ctx.site, name: "Bots", bot_notes_wait: true, actor: ctx.admin)
    Ash.Seed.update!(memory, %{bot_notes_wait: true})

    held =
      KnowledgeNote
      |> Ash.Changeset.for_create(
        :add,
        %{memory_id: memory.id, title: "From a bot", text: "Words."},
        actor: ctx.admin,
        tenant: ctx.site.id,
        context: %{shared: %{hub: %{}}}
      )
      |> Ash.create!()

    assert held.state == :needs_approval
    assert item(held) == nil

    held
    |> Ash.Changeset.for_update(:approve, %{}, actor: ctx.admin, tenant: ctx.site.id)
    |> Ash.update!()

    index!(ctx.site)
    assert [%{text: "Words."}] = pieces(held)
  end

  describe "an item that cannot be indexed" do
    test "a private text waits with a sentence until a person lets it be found", ctx do
      ref = watch_telemetry([Index.failed_event()])
      note = note(ctx, "Write to desk@shop.example for a refund.")
      index!(ctx.site)

      assert %{state: :failed, private: [:email], failure: failure} = item = item(note)
      assert failure =~ "an email address"
      assert pieces(note) == []
      assert_received {_failed, ^ref, %{count: 1}, %{reason: :private, source: "note"}}

      item
      |> Ash.Changeset.for_update(:try_again, %{index_private: true},
        actor: ctx.admin,
        tenant: ctx.site.id
      )
      |> Ash.update!()

      index!(ctx.site)
      assert %{state: :fresh, private: [:email]} = item(note)
      assert [_piece] = pieces(note)
    end

    test "a failed item is skipped the CMS's way: it leaves the count, and Bring back returns it",
         ctx do
      note = note(ctx, "Call +971 4 123 4567.")
      index!(ctx.site)
      item = item(note)

      failed = fn ->
        KnowledgeItem
        |> Ash.Query.for_read(:list, %{states: [:failed]}, actor: ctx.admin, tenant: ctx.site.id)
        |> Ash.count!()
      end

      assert failed.() == 1

      skipped =
        item
        |> Ash.Changeset.for_update(:skip, %{reason: "A number we publish."},
          actor: ctx.admin,
          tenant: ctx.site.id
        )
        |> Ash.update!()

      assert %{state: :skipped, skip_reason: "A number we publish.", skipped_by_id: by} = skipped
      assert by == ctx.admin.id
      assert failed.() == 0
      assert %{success: 0} = index!(ctx.site)

      back =
        skipped
        |> Ash.Changeset.for_update(:bring_back, %{}, actor: ctx.admin, tenant: ctx.site.id)
        |> Ash.update!()

      assert %{state: :failed, skipped_at: nil} = back
      assert failed.() == 1
    end

    test "only a failed item can be tried again or skipped", ctx do
      note = note(ctx)
      index!(ctx.site)

      assert {:error, %Ash.Error.Invalid{}} =
               item(note)
               |> Ash.Changeset.for_update(:try_again, %{}, actor: ctx.admin, tenant: ctx.site.id)
               |> Ash.update()

      assert {:error, %Ash.Error.Invalid{}} =
               item(note)
               |> Ash.Changeset.for_update(:skip, %{}, actor: ctx.admin, tenant: ctx.site.id)
               |> Ash.update()
    end

    test "a job that ran out of tries gives the item up with a sentence", ctx do
      note = note(ctx)

      item(note)
      |> Ash.Changeset.for_update(:give_up, %{}, authorize?: false, tenant: ctx.site.id)
      |> Ash.update!()

      assert %{state: :failed, failure: "Indexing stopped with an error three times."} =
               item(note)
    end
  end

  describe "who reads pieces and items" do
    test "the note's readers read its pieces and its item", ctx do
      note(ctx)
      index!(ctx.site)
      reader = reader(ctx.site)

      assert length(Ash.read!(KnowledgePiece, actor: reader, tenant: ctx.site.id)) == 3
      assert [_item] = Ash.read!(KnowledgeItem, actor: reader, tenant: ctx.site.id)
    end

    test "another site's admin and a person who may not read Knowledge read none", ctx do
      note(ctx)
      index!(ctx.site)

      stranger =
        create_user_with_permissions!(["admin:dashboard:automation:*"],
          site_id: create_site!().id
        )

      assert Ash.read!(KnowledgePiece, actor: stranger, tenant: ctx.site.id) == []

      nobody = reader(ctx.site, permissions: ["admin:dashboard:runtime:page"])
      assert Ash.read!(KnowledgePiece, actor: nobody, tenant: ctx.site.id) == []
    end

    test "a personal note's pieces are read by its owner alone, even by a master", ctx do
      owner = reader(ctx.site, permissions: ["admin:dashboard:automation:knowledge:write"])
      note!(nil, title: "Mine", text: "My own words.", actor: owner)
      index!(ctx.site)

      assert [%{text: "My own words.", scope: :personal}] =
               Ash.read!(KnowledgePiece, actor: owner, tenant: ctx.site.id)

      assert Ash.read!(KnowledgePiece, actor: ctx.admin, tenant: ctx.site.id) == []
    end

    test "a project note's pieces are read by the project's people", ctx do
      note!(ctx.memory,
        title: "Plan",
        text: "The project's plan.",
        scope: :project,
        project_id: ctx.project.id,
        actor: ctx.admin
      )

      index!(ctx.site)

      member = reader(ctx.site, project: ctx.project)
      outsider = reader(ctx.site)
      assert [_piece] = Ash.read!(KnowledgePiece, actor: member, tenant: ctx.site.id)
      assert Ash.read!(KnowledgePiece, actor: outsider, tenant: ctx.site.id) == []
    end

    test "pieces and items are never written by a person", ctx do
      note = note(ctx)
      index!(ctx.site)
      [piece | _rest] = pieces(note)

      assert {:error, %Ash.Error.Forbidden{}} =
               piece
               |> Ash.Changeset.for_destroy(:drop, %{}, actor: ctx.admin, tenant: ctx.site.id)
               |> Ash.destroy()

      assert {:error, %Ash.Error.Forbidden{}} =
               item(note)
               |> Ash.Changeset.for_update(:index, %{}, actor: ctx.admin, tenant: ctx.site.id)
               |> Ash.update()
    end
  end

  describe "the job's queries, as its moduledoc names them" do
    defp job_queries(fun) do
      {_result, queries} = queries(fun)
      Enum.reject(queries, &(&1 in [nil, "oban_jobs"]))
    end

    test "a new note: its item's read, the text, the pieces, one insert, the item's update, then the spaces it wakes",
         ctx do
      note(ctx)

      assert job_queries(fn -> index!(ctx.site) end) == [
               "mishka_automation_knowledge_items",
               "mishka_automation_knowledge_note_versions",
               "mishka_automation_knowledge_pieces",
               "mishka_automation_knowledge_pieces",
               "mishka_automation_knowledge_items",
               "mishka_automation_knowledge_spaces"
             ]
    end

    test "an edit of one paragraph adds one delete, and a run with nothing new writes no piece",
         ctx do
      note = note(ctx)
      index!(ctx.site)
      edit!(note, ctx, String.replace(@text, "one hundred", "two hundred"))

      assert length(job_queries(fn -> index!(ctx.site) end)) == 6

      item = item(note)
      Ash.Seed.update!(item, %{state: :stale})
      AshOban.run_trigger(item, :index, tenant: ctx.site.id)

      assert job_queries(fn -> index!(ctx.site) end) == [
               "mishka_automation_knowledge_items",
               "mishka_automation_knowledge_note_versions",
               "mishka_automation_knowledge_pieces",
               "mishka_automation_knowledge_items"
             ]
    end
  end
end
