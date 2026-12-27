# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.HeldNoteTest do
  @moduledoc """
  A held note never waits with nobody told (`Changes.KnowledgeNoteHeld`), and never leaks: every
  way a text that looks private comes in, every answer to "Where does it belong?", the steps of a
  held note's life, and who finds it before and after.
  """

  use MishkaAutomation.Test.Case, async: true

  import MishkaAutomation.Test.Knowledge

  require Ash.Query

  alias MishkaAutomation.Knowledge
  alias MishkaAutomation.Knowledge.{Capture, KeptNotice, NotePage, Reader}

  alias MishkaAutomation.{
    KnowledgeItem,
    KnowledgeMemory,
    KnowledgeNote,
    KnowledgeShareRequest,
    Scope
  }

  alias MishkaAutomation.Resources.Actions.KnowledgeAgent

  @writer ["admin:dashboard:automation:knowledge", "admin:dashboard:automation:knowledge:write"]
  @phone "Lanterns: call the desk on +971 4 123 4567 before nine."

  setup :automation_site

  setup ctx do
    {:ok, site_memory} = Knowledge.site_memory(ctx.site.id)

    project_memory =
      KnowledgeMemory
      |> Ash.Query.filter(project_id == ^ctx.project.id)
      |> Ash.Query.for_read(:read)
      |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)

    %{
      site_memory: site_memory,
      project_memory: project_memory,
      # Writes, and may not share: one of the project's people, who may add to its memory.
      writer: reader(ctx.site, permissions: @writer, project: ctx.project, role: :editor),
      member: reader(ctx.site, project: ctx.project),
      someone: reader(ctx.site),
      master: create_user_with_permissions!(["*"], [])
    }
  end

  defp reload(%KnowledgeNote{id: id, site_id: site_id}),
    do: Ash.get!(KnowledgeNote, id, action: :engine_read, tenant: site_id, authorize?: false)

  defp note(capture),
    do: Ash.get!(KnowledgeNote, capture.note_id, tenant: capture.site_id, authorize?: false)

  defp requests(note) do
    KnowledgeShareRequest
    |> Ash.Query.filter(note_id == ^note.id)
    |> Ash.count!(tenant: note.site_id, authorize?: false)
  end

  # Who was told that the note is theirs alone and how to share it.
  defp kept_notices(note) do
    MishkaCmsCore.Notify.Notification
    |> Ash.Query.filter(type == ^KeptNotice.notice() and contains(link, ^note.id))
    |> Ash.read!(tenant: note.site_id, authorize?: false)
    |> Enum.map(& &1.user_id)
  end

  defp held?(note), do: match?(%{state: :needs_approval, held_reason: "" <> _why}, reload(note))

  # A run and an agent's step of a run ask as `actor`, an agent over the hub with their key.
  defp run_reader(ctx, actor) do
    {:ok, reader} =
      Reader.new(actor,
        site_id: ctx.site.id,
        project_id: ctx.project.id,
        caller: :step,
        personal: false
      )

    reader
  end

  defp agent_finds(ctx, actor, shared) do
    {:ok, found} =
      KnowledgeAgent.run(
        %{arguments: %{query: "lanterns desk", limit: 8}, context: %{shared: shared}},
        [step: :search],
        %{actor: actor, tenant: ctx.site.id}
      )

    Enum.map(found.hits, & &1.cite.note_id)
  end

  defp finds?(ctx, person, note) do
    index!(ctx.site)
    result = search(person, "lanterns desk", site_id: ctx.site.id)
    refute_leaks(result, person)
    Enum.any?(result.hits, &(&1.note_id == note.id))
  end

  defp hidden!(ctx, note, people) do
    for person <- people, do: refute(finds?(ctx, person, note))

    for person <- [ctx.admin, ctx.writer, ctx.master] do
      refute finds?(ctx, run_reader(ctx, person), note)
      refute note.id in agent_finds(ctx, person, %{hub: %{}, automation_origin: %{run_id: nil}})
    end
  end

  defp ways(ctx) do
    serve_page("<h1>Lanterns</h1><p>#{@phone}</p>")
    file = media_file!(ctx.site, "lanterns.txt", @phone)

    [
      {"text", %{text: @phone}},
      {"link", %{url: "https://docs.example.com/lanterns"}},
      {"file", %{media_id: file.id}},
      {"chat_message", %{text: @phone, from: "Telegram · Desk"}}
    ]
  end

  describe "a capture that looks private and asks where it belongs" do
    test "is told to its owner alone and found by nobody, whichever way it came", ctx do
      reader = reader(ctx.site, permissions: ["admin:dashboard:automation:knowledge:write"])
      media = "admin:dashboard:runtime:media"
      catcher = reader(ctx.site, permissions: [media | @writer])

      for {source, input} <- ways(ctx) do
        capture = capture!(source, input, catcher)
        note = note(capture)
        assert capture.state == :asking, source
        assert held?(note), source
        assert requests(note) == 0

        hidden!(ctx, note, [catcher, ctx.admin, ctx.master, reader])
        {:ok, _cancelled} = Capture.cancel(capture, catcher)
        assert %{state: :archived} = reload(note)
      end
    end

    test "Only me: its owner finds it at once, and nobody else, no run and no agent of theirs",
         ctx do
      for owner <- [ctx.writer, ctx.admin] do
        capture = capture!("text", %{text: @phone}, owner)
        {:ok, saved} = Capture.place(capture, :personal, owner)
        note = note(saved)

        assert %{state: :fresh, held_reason: nil, scope: :personal} = note
        assert requests(note) == 0
        refute Ash.Resource.get_metadata(saved, :waits)
        assert finds?(ctx, owner, note)
        assert note.id in agent_finds(ctx, owner, %{hub: %{}})
        assert %{state: :words} = Capture.progress([saved])[saved.id]

        others = [ctx.writer, ctx.admin, ctx.master, ctx.member] -- [owner]
        hidden!(ctx, note, others)
        for other <- others, do: refute(note.id in agent_finds(ctx, other, %{hub: %{}}))
      end
    end

    test "Only me on a note a master captured is the master's", ctx do
      acting = MishkaCmsCore.Accounts.AdminSite.acting(ctx.master, ctx.site.id)
      capture = capture!("text", %{text: @phone}, acting)
      {:ok, saved} = Capture.place(capture, :personal, acting)
      note = note(saved)
      assert %{state: :fresh, held_reason: nil} = note
      assert finds?(ctx, ctx.master, note)
      hidden!(ctx, note, [ctx.admin, ctx.writer])
    end

    test "a wider place, said by someone who may not share, asks in the same step and is found once approved",
         ctx do
      workflow =
        MishkaAutomation.Test.Factory.create_workflow!([project_id: ctx.project.id], opts(ctx))

      for {place, picked, by, origin} <- [
            {:project, %{}, ctx.member, :held},
            {:workflow, %{workflow_id: workflow.id}, ctx.member, :held},
            {:site, %{}, ctx.someone, :kept}
          ] do
        capture = capture!("text", %{text: @phone}, ctx.writer)
        {:ok, saved} = Capture.place(capture, place, ctx.writer, picked)
        note = note(saved)

        assert held?(note)
        assert Ash.Resource.get_metadata(saved, :waits)
        assert %{state: :held} = Capture.progress([saved])[saved.id]
        assert %{origin: ^origin, to_scope: ^place} = request = share_request(note)
        assert request.why =~ "It looks private"
        hidden!(ctx, note, [ctx.writer, ctx.admin, by])

        assert {:ok, _approved} = decide_share(request, "approved", ctx.admin)
        assert %{state: :fresh, scope: ^place} = reload(note)
        assert finds?(ctx, by, note)
        assert %{state: :words} = Capture.progress([saved])[saved.id]
      end
    end

    test "the project, said by someone who may share notes, needs nobody else", ctx do
      capture = capture!("text", %{text: @phone}, ctx.admin)
      {:ok, saved} = Capture.place(capture, :project, ctx.admin)
      note = note(saved)
      assert %{state: :fresh, held_reason: nil, scope: :project} = note
      assert requests(note) == 0
      assert finds?(ctx, ctx.member, note)
      refute finds?(ctx, ctx.someone, note)
    end

    test "edited or marked old meanwhile, the answer still settles it", ctx do
      capture = capture!("text", %{text: @phone}, ctx.writer)
      {:ok, _edited} = Scope.update(note(capture), :edit, %{text: @phone <> " Now."}, ctx.writer)
      assert share_request(note(capture)) == nil
      {:ok, saved} = Capture.place(capture, :site, ctx.writer)
      assert held?(note(saved))
      assert %{origin: :kept, to_scope: :site} = share_request(note(saved))

      capture = capture!("text", %{text: @phone}, ctx.writer)
      {:ok, _old} = Scope.update(note(capture), :make_old, %{}, ctx.writer)
      assert {:ok, %{state: :saved} = saved} = Capture.place(capture, :personal, ctx.writer)
      assert %{state: :old} = note(saved)
      refute finds?(ctx, ctx.writer, note(saved))
    end

    test "an answer that comes second changes nothing", ctx do
      capture = capture!("text", %{text: @phone}, ctx.writer)
      {:ok, saved} = Capture.place(capture, :personal, ctx.writer)

      assert {:error, :answered} = Capture.place(capture, :site, ctx.writer)
      assert %{state: :fresh} = note = note(saved)
      assert requests(note) == 0
    end
  end

  describe "a place said before the text was read" do
    test "holds it there with its request, whoever said it, and Only me needs nobody", ctx do
      for {place, origin} <- [project: :held, site: :kept] do
        capture = capture!("chat_message", %{text: @phone}, ctx.admin, place: place)
        assert %{state: :saved, place: ^place} = capture
        assert held?(note(capture))
        assert %{origin: ^origin, to_scope: ^place} = share_request(note(capture))
      end

      capture = capture!("chat_message", %{text: @phone}, ctx.admin, place: :personal)
      assert %{state: :fresh} = note(capture)
      assert finds?(ctx, ctx.admin, note(capture))
    end

    test "that cannot be had keeps it in the notebook, once, and asks its owner alone", ctx do
      stranger = reader(ctx.site, permissions: @writer)
      capture = capture!("text", %{text: @phone}, stranger, place: :project)

      assert %{state: :asking} = capture
      assert held?(note(capture))
      assert share_request(note(capture)) == nil

      mine = Ash.Query.filter(KnowledgeNote, owner_id == ^stranger.id)
      assert Ash.count!(mine, tenant: ctx.site.id, authorize?: false) == 1

      assert {:ok, saved} = Capture.place(capture, :personal, stranger)
      assert %{state: :fresh} = note(saved)
      assert share_request(note(saved)) == nil
    end

    test "by a source that captures by itself always waits: a project's with its request, one's own with its owner told",
         ctx do
      {:ok, notebook} = Knowledge.notebook(ctx.admin)

      feed =
        {"application/rss+xml",
         ~s(<?xml version="1.0"?><rss version="2.0"><channel><title>News</title><item><guid>1</guid><title>Lanterns</title><link>https://docs.example.com/news/1</link><description>#{@phone}</description></item></channel></rss>)}

      serve_site(%{"/feed.xml" => feed, "/news/1" => "<h1>Lanterns</h1><p>#{@phone}</p>"})

      for {memory, own?} <- [
            {ctx.project_memory, false},
            {ctx.site_memory, true},
            {notebook, true}
          ] do
        run_source!(source!(memory, ctx.admin))

        [note] =
          KnowledgeNote
          |> Ash.Query.filter(state == :needs_approval)
          |> Ash.read!(tenant: ctx.site.id, authorize?: false)

        if own? do
          assert share_request(note) == nil
          assert kept_notices(note) == [ctx.admin.id]
        else
          assert %{to_scope: :project} = share_request(note)
          assert kept_notices(note) == []
        end

        hidden!(ctx, note, [ctx.admin, ctx.member])
        Scope.destroy(note, :archive, ctx.admin)
      end
    end
  end

  describe "a held note" do
    # Held by the action's own `hold`, as anything but a capture that asks would hold it.
    defp held!(ctx, memory, actor, scope \\ :site) do
      input = %{title: "Lanterns", text: @phone, hold: "It waits."}

      input =
        if memory,
          do: Map.merge(input, %{memory_id: memory.id, scope: scope}),
          else: Map.put(input, :scope, :personal)

      KnowledgeNote
      |> Ash.Changeset.for_create(:add, input, actor: actor, tenant: ctx.site.id)
      |> Ash.create!()
    end

    # A person's own, held by their own hand: nobody else is asked, and they need no notice.
    defp own!(ctx, actor) do
      note = held!(ctx, nil, actor)
      assert share_request(note) == nil
      assert kept_notices(note) == []
      note
    end

    test "opens its request in the action that holds it", ctx do
      note = held!(ctx, ctx.site_memory, ctx.admin)

      assert %{origin: :held, to_scope: :site, why: "It waits."} = share_request(note)
    end

    test "of a person's own is theirs to let go, from its page", ctx do
      note = own!(ctx, ctx.writer)
      hidden!(ctx, note, [ctx.writer, ctx.admin])

      assert {:ok, %{state: :fresh}} = Scope.update(note, :keep_mine, %{}, ctx.writer)
      assert finds?(ctx, ctx.writer, note)
      hidden!(ctx, note, [ctx.admin, ctx.master])
      assert {:ok, page} = NotePage.note(ctx.writer, note.id)
      assert page.state == :fresh

      {:ok, _edited} =
        Scope.update(page, :edit, %{text: @phone <> " Ask for Ana."}, ctx.writer)

      assert finds?(ctx, ctx.writer, note)
    end

    test "is let go for its owner by its owner's own hand alone", ctx do
      note = held!(ctx, nil, ctx.writer)

      for other <- [ctx.admin, ctx.member, ctx.master],
          do: assert({:error, _refused} = Scope.update(note, :keep_mine, %{}, other))

      for shared <- [%{hub: %{client_id: Ash.UUID.generate()}}, %{automation_origin: %{}}] do
        assert {:error, error} =
                 Scope.update(note, :keep_mine, %{}, ctx.writer, context: %{shared: shared})

        assert Exception.message(error) =~ "Only its owner, by hand"
      end

      assert held?(note)
      assert {:ok, _note} = Scope.update(note, :keep_mine, %{}, ctx.writer)
      assert share_request(note) == nil

      shared = held!(ctx, ctx.site_memory, ctx.admin)
      assert {:error, _refused} = Scope.update(shared, :keep_mine, %{}, ctx.admin)
    end

    test "asks again after it was old, archived or edited, and for its new place after a move",
         ctx do
      note = held!(ctx, ctx.project_memory, ctx.admin, :project)
      {:ok, _back} = Scope.update(share_request(note), :take_back, %{}, ctx.admin)
      {:ok, old} = Scope.update(note, :make_old, %{}, ctx.admin)
      assert share_request(note) == nil
      {:ok, back} = Scope.update(old, :make_fresh, %{}, ctx.admin)
      assert held?(note)
      assert %{to_scope: :project} = share_request(note)

      :ok = Scope.destroy(back, :archive, ctx.admin)
      assert share_request(note) == nil
      {:ok, again} = Scope.update(reload(note), :bring_back, %{}, ctx.admin)
      assert %{to_scope: :project} = first = share_request(note)

      {:ok, _edited} = Scope.update(again, :edit, %{text: @phone <> " Now."}, ctx.admin)
      assert share_request(note).id == first.id

      wide = held!(ctx, ctx.site_memory, ctx.admin)
      move = %{memory_id: ctx.project_memory.id, why: "Theirs"}
      {:ok, _moved} = Scope.update(wide, :move, move, ctx.admin)
      assert held?(wide)
      assert %{to_memory_id: memory_id} = share_request(wide)
      assert memory_id == ctx.project_memory.id
    end

    test "approved by hand has no request left", ctx do
      note = held!(ctx, ctx.site_memory, ctx.admin)
      assert {:ok, %{state: :fresh}} = Scope.update(note, :approve, %{}, ctx.admin)
      assert share_request(note) == nil
      assert finds?(ctx, ctx.someone, note)
    end

    test "kept narrow stays held, and its owner may still keep it for themselves", ctx do
      note = own!(ctx, ctx.writer)
      ask = %{note_id: note.id, to_scope: :site, why: "All need it."}

      {:ok, _kept} =
        KnowledgeShareRequest
        |> Ash.Changeset.for_create(:ask, ask, actor: ctx.writer, tenant: ctx.site.id)
        |> Ash.create!()
        |> decide_share("rejected", ctx.admin, note: "No.")

      assert held?(note)
      assert share_request(note) == nil
      assert {:ok, %{state: :fresh}} = Scope.update(note, :keep_mine, %{}, ctx.writer)
    end

    test "a note that is not held costs no query of it", ctx do
      {_note, tables} =
        queries(fn ->
          note!(ctx.site_memory, title: "Plain", text: "Plain.", actor: ctx.admin)
        end)

      refute "mishka_automation_knowledge_share_requests" in tables
    end
  end

  describe "a text written or saved without a hold" do
    test "by hand into the person's own notebook is found by them alone", ctx do
      note = note!(nil, title: "Lanterns", text: @phone, scope: :personal, actor: ctx.writer)
      assert finds?(ctx, ctx.writer, note)
      hidden!(ctx, note, [ctx.admin, ctx.master, ctx.member])
    end

    test "into a memory others read is held back until who manages the memories indexes it anyway",
         ctx do
      note = note!(ctx.site_memory, title: "Lanterns", text: @phone, actor: ctx.admin)
      hidden!(ctx, note, [ctx.admin, ctx.someone])

      item = item(note)
      assert %{state: :failed, private: [:phone]} = item
      assert {:error, _refused} = Scope.update(item, :index_anyway, %{}, ctx.writer)
      assert {:ok, _item} = Scope.update(item, :index_anyway, %{}, ctx.admin)
      assert finds?(ctx, ctx.someone, note)
    end

    test "in a notebook, held back for a source, is its owner's to index anyway", ctx do
      {:ok, notebook} = Knowledge.notebook(ctx.writer)

      note =
        KnowledgeNote
        |> Ash.Changeset.for_create(
          :add,
          %{memory_id: notebook.id, scope: :personal, title: "Lanterns", text: @phone},
          actor: ctx.writer,
          tenant: ctx.site.id,
          context: %{captured: true}
        )
        |> Ash.create!()

      hidden!(ctx, note, [ctx.writer, ctx.admin])

      assert %KnowledgeItem{state: :failed} = item = item(note)
      assert {:error, _refused} = Scope.update(item, :index_anyway, %{}, ctx.admin)
      assert {:ok, _item} = Scope.update(item, :index_anyway, %{}, ctx.writer)
      assert finds?(ctx, ctx.writer, note)
    end
  end
end
