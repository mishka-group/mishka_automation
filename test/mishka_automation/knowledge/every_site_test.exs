# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.EverySiteTest do
  @moduledoc """
  A master on All sites reads and searches the Knowledge of every site at once
  (`MishkaAutomation.Scope.reading/3`, `MishkaAutomation.Knowledge.Search.Everywhere`): the numbers and the
  search take the same number of queries on two sites and on five, a site whose model is another one is
  asked on its own or searched by words and named, and what a master may not read with a site picked
  (another person's own notes) is not found, counted or hinted at here either. A site admin runs none
  of it.
  """

  # `plug_in/2` rebuilds a global event, and the sites are kept in the node's memory.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge

  alias MishkaAutomation.{Events, Knowledge, Scope}
  alias MishkaAutomation.Knowledge.{Capture, Numbers, PageReads}
  alias MishkaAutomation.Knowledge.Search.Everywhere
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @concepts [["refund", "money back"], ["shipping", "delivery"]]

  @every_site_reads [
    {MishkaAutomation.KnowledgeNote, :master_read},
    {MishkaAutomation.KnowledgeNote, :master_board},
    {MishkaAutomation.KnowledgeNote, :master_with_archived},
    {MishkaAutomation.KnowledgeMemory, :master_read},
    {MishkaAutomation.KnowledgeMemory, :master_cards},
    {MishkaAutomation.KnowledgeItem, :master_read},
    {MishkaAutomation.KnowledgeItem, :master_list},
    {MishkaAutomation.KnowledgePiece, :master_read},
    {MishkaAutomation.KnowledgeVector, :master_read},
    {MishkaAutomation.KnowledgeRead, :master_read},
    {MishkaAutomation.KnowledgeSearch, :master_read},
    {MishkaAutomation.KnowledgeSearch, :master_runs_today},
    {MishkaAutomation.KnowledgeCapture, :master_read},
    {MishkaAutomation.KnowledgeCapture, :master_today},
    {MishkaAutomation.KnowledgeShareRequest, :master_read},
    {MishkaAutomation.KnowledgeShareRequest, :master_open_list},
    {MishkaAutomation.KnowledgeSource, :master_read},
    {MishkaAutomation.KnowledgeSource, :master_list}
  ]

  setup :automation_site

  setup %{site: site, admin: admin} do
    master =
      ["*"] |> create_user_with_permissions!(site_id: nil) |> AccessPermissions.with_permissions()

    other = create_site!()

    other_admin =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    %{
      master: master,
      other: other,
      other_admin: other_admin,
      here: kept(site, admin, "Refunds here", "A refund takes 14 days."),
      there: kept(other, other_admin, "Refunds there", "A refund takes 30 days.")
    }
  end

  defp kept(site, actor, title, text) do
    {:ok, memory} = Knowledge.site_memory(site.id)
    note = note!(memory, title: title, text: text, actor: actor)
    index!(site)
    note
  end

  defp more_sites(count) do
    for at <- 1..count do
      site = create_site!()
      admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
      kept(site, admin, "Refunds #{at}", "A refund takes #{at} days.")
      site
    end
  end

  defp found(master, question, opts \\ []) do
    {:ok, result} = Everywhere.run(question, master, opts)
    result
  end

  describe "the reads of every site" do
    test "a site admin is refused every one, under any site's tenant and under none", ctx do
      for {resource, action} <- @every_site_reads,
          tenant <- [nil, ctx.site.id, ctx.other.id] do
        refused =
          resource
          |> Ash.Query.for_read(action, %{}, actor: ctx.other_admin, tenant: tenant)
          |> Ash.read()

        assert {:error, %struct{}} = refused
        assert struct in [Ash.Error.Invalid, Ash.Error.Forbidden]
      end
    end

    test "a master without the permission is refused", ctx do
      outsider = create_user_with_permissions!(["admin:dashboard:runtime:page"], site_id: nil)

      assert ctx.here |> Map.get(:__struct__) |> Scope.reading(outsider, nil) |> Ash.read!() == []
    end

    test "a master reads the notes of both sites, and nobody else's own", ctx do
      mine = note!(nil, title: "Mine alone", text: "A refund secret.", actor: ctx.admin)

      ids =
        MishkaAutomation.KnowledgeNote
        |> Scope.reading(ctx.master, nil)
        |> Ash.read!()
        |> Enum.map(& &1.id)

      assert ctx.here.id in ids
      assert ctx.there.id in ids
      refute mine.id in ids
    end
  end

  describe "the numbers" do
    test "count every site a master reads, without another person's own notes", ctx do
      before = Numbers.notes(ctx.master, nil)
      note!(nil, title: "Mine alone", text: "A refund secret.", actor: ctx.admin)
      index!(ctx.site)

      assert before.total ==
               Numbers.notes(ctx.master, ctx.site.id).total +
                 Numbers.notes(ctx.master, ctx.other.id).total

      assert Numbers.notes(ctx.master, nil) == before

      assert Numbers.pieces(ctx.master, nil).count ==
               Numbers.pieces(ctx.master, ctx.site.id).count +
                 Numbers.pieces(ctx.master, ctx.other.id).count
    end

    test "take the same queries on two sites and on five", ctx do
      reads = fn ->
        {:ok, _numbers} = PageReads.numbers(ctx.master, nil)
        {:ok, _kinds} = PageReads.kinds(ctx.master, nil, %{})
        {:ok, _trail} = PageReads.trail(ctx.master, nil)
      end

      reads.()
      {_read, on_two} = queries(reads)
      more_sites(3)
      {_read, on_five} = queries(reads)

      assert on_five == on_two
    end
  end

  describe "the search of every site" do
    test "finds the notes of each site by words, and names the site of each", ctx do
      result = found(ctx.master, "refund")

      assert result.mode == :words
      assert result.said == nil
      assert result |> sites() |> Enum.sort() == Enum.sort([ctx.site.id, ctx.other.id])
      assert_found(result, ctx.here)
      assert_found(result, ctx.there)
    end

    test "never finds or hints at another person's own note, and finds the master's", ctx do
      hidden = note!(nil, title: "Mine alone", text: "The zebra refund.", actor: ctx.admin)

      {:ok, notebook} = Knowledge.notebook(ctx.master, ctx.site.id)

      own =
        note!(notebook,
          title: "The master's own",
          text: "The zebra rule.",
          scope: :personal,
          actor: Scope.on_site(ctx.master, ctx.site.id)
        )

      index!(ctx.site)
      result = found(ctx.master, "zebra")

      refute_found(result, hidden)
      assert_found(result, own)
      assert length(result.hits) == 1
      assert result.dropped == 0
    end

    test "is a master's alone", ctx do
      assert {:error, "Name the site to search."} = Everywhere.run("refund", ctx.admin)
    end

    test "takes the same queries on two sites and on five", ctx do
      found(ctx.master, "refund")
      {_result, on_two} = queries(fn -> found(ctx.master, "refund", limit: 2) end)
      more_sites(3)
      {result, on_five} = queries(fn -> found(ctx.master, "refund", limit: 2) end)

      assert length(result.hits) == 2
      assert on_five == on_two
    end

    test "asks sites of one model together and names those searched by words alone", ctx do
      [third] = more_sites(1)
      for site <- [ctx.site, ctx.other], do: stub_embedder(site, @concepts)
      for site <- [ctx.site, ctx.other], do: embed!(site)

      result = found(ctx.master, "money back")

      assert result.mode == :hybrid
      assert_found(result, ctx.here)
      assert_found(result, ctx.there)
      assert result.said =~ third.name
      refute result.said =~ ctx.other.name
    end

    test "asks each model on its own, so no site's vectors are ranked by another's model", ctx do
      stub_embedder(ctx.site, @concepts)
      stub_embedder(ctx.other, @concepts, model: "concepts.v2")
      for site <- [ctx.site, ctx.other], do: embed!(site)

      groups = Everywhere.models(Knowledge.Spaces.every_live())
      assert length(groups) == 2

      result = found(ctx.master, "money back")
      assert_found(result, ctx.here)
      assert_found(result, ctx.there)
      assert result.said == nil
    end
  end

  describe "a site whose plugins refuse the question" do
    defmodule NotThere do
      @moduledoc false
      def call(%{reader: %{site_id: site_id}} = data) do
        case :persistent_term.get(__MODULE__) do
          ^site_id -> {:reply, %{data | refuse: "Not here."}}
          _other -> {:reply, data}
        end
      end
    end

    test "is not searched and is named", ctx do
      :persistent_term.put(NotThere, ctx.other.id)
      on_exit(fn -> :persistent_term.erase(NotThere) end)
      plug_in(Events.knowledge_search_before(), NotThere)

      result = found(ctx.master, "refund")
      assert sites(result) == [ctx.site.id]
      assert result.said =~ ctx.other.name
      refute result.said =~ ctx.site.name
    end
  end

  describe "the captures of several sites" do
    test "are followed in as many queries as one site's", ctx do
      capture = fn site, note ->
        %MishkaAutomation.KnowledgeCapture{
          id: Ash.UUID.generate(),
          site_id: site.id,
          note_id: note.id,
          place: :project,
          state: :saved,
          steps: []
        }
      end

      one = capture.(ctx.site, ctx.here)
      two = capture.(ctx.other, ctx.there)

      {progress, _queries} = queries(fn -> Capture.progress([one, two]) end)
      assert progress[one.id].state == :words
      assert progress[two.id].state == :words
      assert progress[two.id].pieces > 0
    end
  end

  defp sites(result), do: result.hits |> Enum.map(& &1.site_id) |> Enum.uniq()
end
