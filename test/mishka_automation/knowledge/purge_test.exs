# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.PurgeTest do
  @moduledoc """
  Knowledge's three purges keep it small at scale (#245), each deleting what it should and
  nothing else: the search log's rows past the site's "Keep the Knowledge search log for" (365
  days unless set), a retired space's vectors, and a note archived more than 90 days ago.
  """

  use MishkaAutomation.Test.Case, async: true

  import MishkaAutomation.Test.Knowledge

  require Ash.Query

  alias MishkaAutomation.{
    Knowledge,
    KnowledgeNote,
    KnowledgeNoteDay,
    KnowledgeRead,
    KnowledgeSearch,
    KnowledgeSpace,
    KnowledgeVector
  }

  alias MishkaAutomation.Knowledge.Reader
  alias MishkaAutomation.Resources.Actions.PurgeSearches
  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaAutomation.Test.Receipts, as: Fixture

  @engine %{private: %{ash_oban?: true}}
  @concepts [["refund", "money back"], ["shipping", "delivery"]]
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
    {:ok, memory} = Knowledge.site_memory(site.id)
    %{memory: memory}
  end

  defp searches(site_id),
    do:
      KnowledgeSearch
      |> Ash.Query.sort(inserted_at: :asc)
      |> Ash.read!(tenant: site_id, authorize?: false)

  # A search of `admin` kept `days_ago` days ago, as search keeps one.
  defp searched!(admin, site_id, days_ago) do
    Ash.Seed.seed!(KnowledgeSearch, %{
      site_id: site_id,
      by_id: admin.id,
      caller: :page,
      mode: :words,
      hits: 1,
      arms: ["words"],
      inserted_at: DateTime.add(DateTime.utc_now(), -days_ago, :day)
    })
  end

  defp purge_searches!(site_id),
    do: MishkaAutomation.purge_knowledge_searches!(tenant: site_id, context: @engine)

  describe "the search log" do
    test "rows past 365 days go; newer rows, the run's reads and the notes' finds stay", ctx do
      note = note!(ctx.memory, title: "Refunds", text: "Refunds take 14 days.", actor: ctx.admin)
      index!(ctx.site)
      opts = [actor: ctx.admin, tenant: ctx.site.id]
      workflow = published_workflow!(%{project_id: ctx.project.id, draft: @draft}, opts)
      run = start_run!(%{workflow_id: workflow.id}, opts)
      {:ok, reader} = Reader.for_run(run, "one", ctx.admin)
      {:ok, %{search_id: search_id}} = Knowledge.search("refunds", reader)

      Ash.Seed.update!(
        Ash.get!(KnowledgeSearch, search_id, tenant: ctx.site.id, authorize?: false),
        %{inserted_at: DateTime.add(DateTime.utc_now(), -400, :day)}
      )

      kept = searched!(ctx.admin, ctx.site.id, 300)

      assert purge_searches!(ctx.site.id) == 1
      assert Enum.map(searches(ctx.site.id), & &1.id) == [kept.id]

      assert [%{search_id: nil, note_id: note_id, outcome: :read}] =
               Ash.read!(KnowledgeRead, tenant: ctx.site.id, authorize?: false)

      assert note_id == note.id
      assert [%{finds: 1}] = Ash.read!(KnowledgeNoteDay, tenant: ctx.site.id, authorize?: false)
    end

    test "the site's own days are kept, another site's rows stay, in slices of 1,000", ctx do
      other = create_site!()

      other_admin =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      for _at <- 1..3, do: searched!(ctx.admin, ctx.site.id, 40)
      searched!(ctx.admin, ctx.site.id, 10)
      searched!(other_admin, other.id, 40)

      assert purge_searches!(ctx.site.id) == 0

      Fixture.setting!(ctx.site.id, "automation.knowledge.search_days", 30)
      assert SiteLimits.knowledge_search_days(ctx.site.id) == 30
      ref = watch_telemetry([PurgeSearches.purged_event()])

      assert purge_searches!(ctx.site.id) == 3
      assert_received {_purged, ^ref, %{count: 3}, %{site_id: site_id}}
      assert site_id == ctx.site.id
      assert length(searches(ctx.site.id)) == 1
      assert length(searches(other.id)) == 1
    end
  end

  describe "a retired space" do
    test "its vectors go, the live space's and another site's stay", ctx do
      other = create_site!()
      {:ok, other_memory} = Knowledge.site_memory(other.id)

      other_admin =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      for {site, memory, admin} <- [
            {ctx.site, ctx.memory, ctx.admin},
            {other, other_memory, other_admin}
          ] do
        stub_embedder(site, @concepts)
        note!(memory, title: "Refunds", text: "Refunds take 14 days.", actor: admin)
        index!(site)
        embed!(site)
      end

      old = live_space(ctx.site.id)
      new = stub_embedder(ctx.site, @concepts, model: "concepts.v2")
      embed!(ctx.site)

      assert %{state: :retired} =
               Ash.get!(KnowledgeSpace, old.id, tenant: ctx.site.id, authorize?: false)

      AshOban.Test.schedule_and_run_triggers({KnowledgeSpace, :purge},
        queue: :knowledge_embed,
        with_safety: false,
        with_scheduled: true
      )

      assert vectors(old) == []
      assert vectors(new) != []
      assert other.id |> live_space() |> vectors() != []
    end
  end

  describe "an archived note" do
    test "it goes after 90 days; one archived since fewer and a fresh one stay", ctx do
      notes =
        for title <- ["Long gone", "Lately gone", "Here"],
            do: note!(ctx.memory, title: title, text: "#{title}.", actor: ctx.admin)

      [long, lately, _here] = notes
      for note <- [long, lately], do: :ok = MishkaAutomation.archive_note!(note, actor: ctx.admin)

      for {note, days} <- [{long, 91}, {lately, 10}] do
        KnowledgeNote
        |> Ash.Query.for_read(:engine_read, %{}, tenant: ctx.site.id, authorize?: false)
        |> Ash.Query.filter(id == ^note.id)
        |> Ash.read_one!()
        |> Ash.Seed.update!(%{archived_at: DateTime.add(DateTime.utc_now(), -days, :day)})
      end

      AshOban.Test.schedule_and_run_triggers({KnowledgeNote, :purge})

      assert KnowledgeNote
             |> Ash.Query.for_read(:engine_read, %{}, tenant: ctx.site.id, authorize?: false)
             |> Ash.read!()
             |> Enum.map(& &1.title)
             |> Enum.sort() == ["Here", "Lately gone"]
    end
  end

  defp live_space(site_id) do
    KnowledgeSpace
    |> Ash.Query.filter(state == :live)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  defp vectors(space) do
    KnowledgeVector
    |> Ash.Query.filter(space_id == ^space.id)
    |> Ash.read!(tenant: space.site_id, authorize?: false)
  end
end
