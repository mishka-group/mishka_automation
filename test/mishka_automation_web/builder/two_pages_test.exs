# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.TwoPagesTest do
  @moduledoc """
  One workflow open in two pages of the builder, of one person and of two:

    * the page that watches shows what the page that edits saved, in its open forms, its title, its
      level and its settings, and "Edit here" goes on from there;
    * what is typed in the page that edits stays in the form it is typed in;
    * nothing that saves can be done from the page that watches, and it says why;
    * a form that comes back after a dropped connection never writes its old text over a newer one.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.EditorSession
  import MishkaCmsCore.Test.Admin
  import MishkaCmsCore.Test.Text

  alias MishkaAutomation.Builder.{Agent, Edits, RollBack}
  alias MishkaAutomation.{Template, Workflow, WorkflowDraft}
  alias MishkaAutomationWeb.Builder.{Document, DraftsTab, WorkflowKind}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.{AgentAccess, DocumentSession}
  alias MishkaCmsBuilder.States.EditorSessionState
  alias MishkaGervaz.ResourceInfo

  @draft %{
    "triggers" => [%{"type" => "manual"}],
    "groups" => [
      %{"key" => "main", "name" => "Main"},
      %{"key" => "next", "name" => "Next"}
    ],
    "steps" => [
      %{
        "id" => "tell",
        "group" => "main",
        "type" => "http",
        "name" => "Tell the shop",
        "settings" => %{"url" => "https://a.example/one", "method" => "POST"}
      },
      %{
        "id" => "wait",
        "group" => "next",
        "type" => "delay",
        "name" => "Wait",
        "settings" => %{"seconds" => 5}
      }
    ],
    "pipes" => [%{"from" => "main", "to" => "next"}]
  }

  setup :serve_localhost!

  setup %{site: site} do
    master = create_admin("two-pages@example.com")
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!(%{name: "Ops"}, actor: master, tenant: site.id)

    workflow =
      create_workflow!(%{name: "Walk", project_id: project.id, draft: @draft},
        actor: master,
        tenant: site.id
      )

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{
      workflow: workflow,
      master: master,
      admin: admin,
      conns: %{
        master: log_in(build_conn_for_host(), master),
        admin: log_in(build_conn_for_host(), admin)
      }
    }
  end

  defp open(conn, workflow, opts \\ [step: "tell"]) do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, opts))
    render_async(view)
    view
  end

  # The first page watches, the second edits: the newest page of one person takes the draft.
  defp two_tabs(conn, workflow, opts \\ [step: "tell"]) do
    watcher = open(conn, workflow, opts)
    editor = open(conn, workflow, opts)
    settle(watcher)
    assert has_element?(watcher, "#pb-kind-watching")
    refute has_element?(editor, "#pb-kind-watching")
    {watcher, editor}
  end

  # What one page announces is in the other's mailbox once its own event is answered, and the
  # second render answers after what the first one sent itself.
  defp settle(view) do
    render(view)
    render(view)
  end

  defp edit_here(view, other) do
    view |> element("[phx-click=claim_hold]") |> render_click()
    settle(other)
    settle(view)
    refute has_element?(view, "#pb-kind-watching")
    assert has_element?(other, "#pb-kind-watching")
    view
  end

  @setup "form[id^=step-setup-tell]"

  defp type_url(view, url) do
    view
    |> form(@setup, %{"form" => %{"settings" => %{"url" => url}}})
    |> render_change(%{"_target" => ["form", "settings", "url"]})

    settle(view)
  end

  defp url?(view, url),
    do:
      has_element?(view, "#{@setup} [name='form[settings][url]']", url) or
        has_element?(view, "#{@setup} [name='form[settings][url]'][value='#{url}']")

  defp saved_url(workflow) do
    session(workflow).document.nodes
    |> Enum.find(&(&1.id == "tell"))
    |> get_in([Access.key(:data), "settings", "url"])
  end

  defp base(view) do
    [value] =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("input[name=_base][form^=step-setup-tell]")
      |> LazyHTML.attribute("value")

    value
  end

  defp stored(%{workflow: workflow, master: master, site: site}),
    do: Ash.get!(Workflow, workflow.id, actor: master, tenant: site.id)

  describe "one person's two tabs" do
    for who <- [:master, :admin] do
      test "the watching one follows what is typed, and Edit here goes on from it (#{who})",
           ctx do
        {first, second} = two_tabs(ctx.conns[unquote(who)], ctx.workflow)

        type_url(second, "https://a.example/two")
        settle(first)
        assert url?(first, "https://a.example/two")

        edit_here(first, second)
        assert url?(first, "https://a.example/two")

        type_url(first, "https://a.example/two/three")
        settle(second)
        assert saved_url(ctx.workflow) == "https://a.example/two/three"
        assert url?(second, "https://a.example/two/three")
      end
    end

    test "what is typed in the tab that edits keeps its form, and it keeps the answer of an early letter",
         ctx do
      {_first, second} = two_tabs(ctx.conns.master, ctx.workflow)
      form = element(second, @setup)
      sent = base(second)

      for url <- ["https://a.example/a", "https://a.example/ab"] do
        render_change(form, %{"_base" => sent, "form" => %{"settings" => %{"url" => url}}})
      end

      settle(second)
      assert saved_url(ctx.workflow) == "https://a.example/ab"
      assert has_element?(second, "#step-setup-tell-form")
      refute base(second) == sent
    end

    test "a change sent from the watching tab is refused, said, and its form shows what is saved",
         ctx do
      {first, second} = two_tabs(ctx.conns.master, ctx.workflow)
      type_url(second, "https://a.example/two")

      type_url(first, "https://a.example/old")
      assert unmarked(flashes(first)) =~ "You are editing this in another tab."
      assert saved_url(ctx.workflow) == "https://a.example/two"
      assert url?(first, "https://a.example/two")
    end

    test "a tab that comes back after its connection dropped does not write over what is newer",
         ctx do
      {first, second} = two_tabs(ctx.conns.master, ctx.workflow)
      old = base(second)

      # The second tab drops; the first takes the draft and types.
      GenServer.stop(second.pid)
      settle(first)

      if has_element?(first, "[phx-click=claim_hold]"),
        do: first |> element("[phx-click=claim_hold]") |> render_click()

      type_url(first, "https://a.example/newer")
      assert saved_url(ctx.workflow) == "https://a.example/newer"

      # It comes back and the browser sends what its form held before.
      back = open(ctx.conns.master, ctx.workflow)
      settle(back)

      back
      |> element(@setup)
      |> render_change(%{
        "_base" => old,
        "form" => %{"settings" => %{"url" => "https://a.example/lost"}}
      })

      settle(back)
      assert saved_url(ctx.workflow) == "https://a.example/newer"
      assert unmarked(flashes(back)) =~ "This part was changed in another place"
      assert url?(back, "https://a.example/newer")

      # Text typed over what is still saved is kept when the page comes back.
      [_opened, mark] = String.split(base(back), ":")

      back
      |> element(@setup)
      |> render_change(%{
        "_base" => "gone:" <> mark,
        "form" => %{"settings" => %{"url" => "https://a.example/kept"}}
      })

      assert saved_url(ctx.workflow) == "https://a.example/kept"
    end

    test "a group, a pipe, a guard and the workflow's inputs follow too", ctx do
      {first, second} = two_tabs(ctx.conns.master, ctx.workflow)
      for view <- [first, second], do: view |> element("#step-chip-guard") |> render_click()

      second
      |> form("form[id^=step-guard-tell]", %{"form" => %{"timeout_seconds" => "77"}})
      |> render_change()

      settle(first)

      assert has_element?(
               first,
               "[id^=step-guard-tell] [name='form[timeout_seconds]'][value='77']"
             )

      for view <- [first, second],
          do: render_hook(view, "select", %{"type" => "container", "id" => "main"})

      second
      |> form("form[id^=group-setup-main]", %{"form" => %{"note" => "Looked at"}})
      |> render_change()

      settle(first)

      assert first
             |> element("form[id^=group-setup-main] [name='form[note]']")
             |> render() =~ "Looked at"

      [%{id: pipe}] = session(ctx.workflow).document.edges

      for view <- [first, second],
          do: render_hook(view, "select", %{"type" => "edge", "id" => pipe})

      second
      |> form("form[id^=pipe-rule-]", %{
        "form" => %{"rule" => ~s(steps.tell.output.status == "ok")}
      })
      |> render_change()

      settle(first)

      assert first
             |> element("form[id^=pipe-rule-] [name='form[rule]']")
             |> render() =~ "steps.tell.output.status"
    end
  end

  describe "two people" do
    test "the one who watches follows, and starts from the newest state when they edit", ctx do
      editor = open(ctx.conns.master, ctx.workflow)
      watcher = open(ctx.conns.admin, ctx.workflow)
      settle(watcher)
      assert has_element?(watcher, "#pb-kind-watching")
      Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, "automation:workflow:#{ctx.workflow.id}")

      type_url(editor, "https://a.example/two")

      # The draft is saved in a task; the watching page adopts it once it is.
      render_async(editor)
      assert_receive %Phoenix.Socket.Broadcast{event: "master_save_draft"}
      settle(editor)
      settle(watcher)
      assert url?(watcher, "https://a.example/two")

      type_url(watcher, "https://a.example/theirs")
      assert unmarked(flashes(watcher)) =~ "is editing this"
      assert url?(watcher, "https://a.example/two")

      # The one who edited leaves, and the one who watched goes on from their last change.
      down = Process.monitor(editor.pid)
      GenServer.stop(editor.pid)
      assert_receive {:DOWN, ^down, :process, _pid, _reason}
      settle(watcher)
      refute has_element?(watcher, "#pb-kind-watching")
      assert url?(watcher, "https://a.example/two")

      type_url(watcher, "https://a.example/two/more")
      assert url?(watcher, "https://a.example/two/more")
    end
  end

  describe "what is written to the workflow at once" do
    test "a new name, level and Tell the owner show in the other tab", ctx do
      {first, second} = two_tabs(ctx.conns.master, ctx.workflow, [])
      for view <- [first, second], do: render_hook(view, "set_left_tab", %{"tab" => "inspector"})

      second |> element("#pb-kind-title") |> render_click()

      second
      |> form("#pb-kind-window-body-rename-form", %{"form" => %{"name" => "Run"}})
      |> render_submit()

      settle(first)
      assert unmarked(render(first)) =~ "Run"
      assert has_element?(first, "#pb-kind-title", "Run")

      second
      |> form("#workflow-tell-owner-form", %{"form" => %{"tell_owner" => "email"}})
      |> render_submit()

      settle(first)

      assert has_element?(
               first,
               "#workflow-tell-owner-form [name='form[tell_owner]'] option[selected][value=email]"
             )

      render_click(second, "kind_action", %{"key" => "level"})
      render_async(second)
      second |> element("[data-testid=builder-level-lower-open]") |> render_click()

      second
      |> form("[data-testid=builder-level-lower-form] form")
      |> render_submit(%{"form" => %{"level" => "1", "reason" => "It failed twice"}})

      settle(first)
      assert unmarked(render(first)) =~ "L1 · asks every time"
    end

    test "the page that follows them reads nothing: the message carries the row", ctx do
      message = %Phoenix.Socket.Broadcast{
        event: "updated",
        payload: %{data: ctx.workflow, changeset: %{data: ctx.workflow}}
      }

      overlay = %{run: nil, name: "Older", level: 3, tell_owner: :admin}
      page = %{id: ctx.workflow.id, token: nil, actor: ctx.master, site_id: ctx.site.id}

      assert {{:ok, next}, []} =
               MishkaAutomation.Test.Case.queries(fn ->
                 Document.overlay(message, overlay, page)
               end)

      assert %{name: "Walk", level: 2} = next
      assert_received {:kind_retitle, "Walk"}
    end

    test "Rename of a step and of a group says why from the tab that watches", ctx do
      {first, second} = two_tabs(ctx.conns.master, ctx.workflow)

      for {selector, part} <- [
            {"#step-rename", %{"type" => "node", "id" => "tell"}},
            {"#group-rename", %{"type" => "container", "id" => "main"}}
          ] do
        for view <- [first, second], do: render_hook(view, "select", part)
        first |> element(selector) |> render_click()
        assert unmarked(flashes(first)) =~ "You are editing this in another tab."
        assert has_element?(second, selector <> "[phx-click*='pb:graph-rename']")
      end

      edit_here(first, second)
      assert has_element?(first, "#group-rename[phx-click*='pb:graph-rename']")
      assert has_element?(second, "#group-rename[phx-click=rename]")
    end

    test "none of it can be done from the tab that watches, and it says why", ctx do
      {:ok, _named} =
        MishkaAutomation.Scope.create(
          WorkflowDraft,
          :save_as,
          %{workflow_id: ctx.workflow.id, name: "Kept", draft: @draft},
          ctx.master,
          ctx.site.id
        )

      {first, second} = two_tabs(ctx.conns.master, ctx.workflow, [])
      render_hook(first, "set_left_tab", %{"tab" => "inspector"})
      before = stored(ctx)

      sent(first, "rename", "#pb-kind-window-body-rename-form", %{"name" => "Taken"})

      sent(first, "save_template", "#pb-kind-window-body-save-template-form", %{
        "workflow_id" => ctx.workflow.id,
        "name" => "Taken",
        "who" => "project"
      })

      render_click(first, "kind_action", %{"key" => "level"})
      render_async(first)
      first |> element("[data-testid=builder-level-lower-open]") |> render_click()
      refute has_element?(first, "[data-testid=builder-level-lower-form] form")
      assert refused?(first)
      render_click(first, "close_window", %{})

      first
      |> form("#workflow-tell-owner-form", %{"form" => %{"tell_owner" => "email"}})
      |> render_submit()

      assert refused?(first)

      render_click(first, "open_sheet", %{"tab" => "drafts"})
      render_async(first)

      first |> element("[data-testid=builder-draft-copy]") |> render_click()
      assert refused?(first)

      kept = &Map.take(&1, [:name, :level, :tell_owner])
      assert kept.(stored(ctx)) == kept.(before)

      assert {:ok, [%{name: "Kept"}]} =
               MishkaAutomation.named_drafts(ctx.workflow.id,
                 actor: ctx.master,
                 tenant: ctx.site.id
               )

      assert %{actor: ctx.master, site_id: ctx.site.id}
             |> Template.list()
             |> Enum.filter(& &1.saved?) == []

      assert unmarked(render(second)) =~ "Walk"
    end

    test "a roll back and a draft's delete ask the lock of the page they are sent from", ctx do
      view = open(ctx.conns.master, ctx.workflow, [])
      token = session(ctx.workflow).token
      state = %{defaults: %{token: token}}

      # The lock is the page's own, so this process stands in for one that watches.
      assert Edits.held(%{"reason" => "Why"}, state) == %{"reason" => "Why"}
      url_state = DraftsTab.url_state(ctx.workflow.id, token)
      mine = %WorkflowDraft{workflow_id: ctx.workflow.id}
      assert DraftsTab.deletable(mine, url_state) == :ok

      :ok = DocumentSession.lock(token, "You only watch.")
      assert Edits.held(%{"reason" => "Why"}, state) == {:halt, "You only watch."}
      assert DraftsTab.deletable(mine, url_state) == {:halt, {:error, "You only watch."}}
      assert is_function(ResourceInfo.form_hooks(RollBack)[:before_save])
      refute has_element?(view, "#pb-kind-watching")
    end
  end

  describe "the History" do
    test "names what was typed and where, one field one step's words, another its own", ctx do
      view = open(ctx.conns.master, ctx.workflow)

      type_url(view, "https://a.example/t")
      typed = session(ctx.workflow).last_entry
      assert typed.label == "Address of Tell the shop"

      type_url(view, "https://a.example/tw")
      again = session(ctx.workflow).last_entry
      assert {again.node_id, again.field} == {typed.node_id, typed.field}
      assert {typed.node_id, typed.field} == {"tell", "typed:url"}

      view
      |> form(@setup, %{"form" => %{"settings" => %{"method" => "PUT"}}})
      |> render_change(%{"_target" => ["form", "settings", "method"]})

      other = session(ctx.workflow).last_entry
      refute other.field == typed.field
      refute other.label == typed.label
      assert other.label =~ "of Tell the shop"
    end
  end

  describe "what may be published" do
    setup ctx do
      start_run!(%{workflow_id: ctx.workflow.id, sandbox: true},
        actor: ctx.master,
        tenant: ctx.site.id
      )

      :ok
    end

    for who <- [:master, :admin] do
      test "the watching tab follows a publish, a draft, a roll back, an archive and a restore (#{who})",
           ctx do
        {first, second} = two_tabs(ctx.conns[unquote(who)], ctx.workflow)
        assert stage(first) == {"Draft, never published", "Publish v1"}

        # Saved in the builder first, so the version keeps the places the builder gave the groups.
        second
        |> form(@setup, %{"form" => %{"settings" => %{"method" => "PUT"}}})
        |> render_change(%{"_target" => ["form", "settings", "method"]})

        render_async(second)
        render_click(second, "stage_publish", %{})
        render_async(second)

        second
        |> form("[data-testid=builder-publish-window] form", %{"form" => %{"note" => "First"}})
        |> render_submit()

        assert followed(second) == {"v1 live", "v1 is live"}
        assert followed(first) == {"v1 live", "v1 is live"}
        assert waits?(first)

        type_url(second, "https://a.example/two")
        render_async(second)
        assert followed(first) == {"v2 draft · v1 live", "Publish v2"}

        render_hook(second, "undo", %{})
        render_async(second)
        assert url?(second, "https://a.example/one")
        assert followed(second) == {"v1 live", "v1 is live"}
        assert followed(first) == {"v1 live", "v1 is live"}

        type_url(second, "https://a.example/three")
        render_async(second)
        assert followed(first) == {"v2 draft · v1 live", "Publish v2"}

        moved(ctx, :restore, %{version_id: stored(ctx).live_version_id})
        assert followed(first) == {"v2 live", "v2 is live"}

        moved(ctx, :archive, %{reason: "Over"})
        assert {"Archived", _label} = followed(first)
        assert has_element?(first, "#pb-kind-stage[data-state=locked]")
        assert waits?(first)

        moved(ctx, :unarchive, %{})
        assert followed(first) == {"v2 live", "v2 is live"}
        refute has_element?(first, "#pb-kind-stage[data-state=locked]")
      end
    end

    for who <- [:master, :admin] do
      test "a draft an agent keeps can be published from the page that edits (#{who})", ctx do
        person = ctx[unquote(who)]
        {watcher, editor} = two_tabs(ctx.conns[unquote(who)], ctx.workflow)

        # Saved in the builder first, as in the test above.
        editor
        |> form(@setup, %{"form" => %{"settings" => %{"method" => "PUT"}}})
        |> render_change(%{"_target" => ["form", "settings", "method"]})

        render_async(editor)
        render_click(editor, "stage_publish", %{})
        render_async(editor)

        editor
        |> form("[data-testid=builder-publish-window] form", %{"form" => %{"note" => "First"}})
        |> render_submit()

        assert followed(editor) == {"v1 live", "v1 is live"}

        {:ok, _on} = AgentAccess.turn_on({:kind, WorkflowKind.key()}, ctx.workflow, person)
        %{draft: draft, draft_revision: stamp} = stored(ctx)

        draft =
          update_in(draft["steps"], fn steps ->
            Enum.map(steps, fn
              %{"id" => "tell"} = step ->
                put_in(step["settings"]["url"], "https://a.example/agent")

              step ->
                step
            end)
          end)

        assert {:ok, _kept} =
                 Agent
                 |> Ash.ActionInput.for_action(
                   :draft,
                   %{id: ctx.workflow.id, draft: draft, stamp: stamp},
                   actor: person,
                   tenant: ctx.site.id,
                   context: %{shared: %{hub: %{client_name: "Claude Code"}}}
                 )
                 |> Ash.run_action()

        assert followed(editor) == {"v2 draft · v1 live", "Publish v2"}
        assert url?(editor, "https://a.example/agent")
        assert followed(watcher) == {"v2 draft · v1 live", "Publish v2"}

        render_hook(editor, "undo", %{})
        render_async(editor)
        assert followed(editor) == {"v1 live", "v1 is live"}
      end
    end

    test "a message reads the stage again once, and only when it moved", ctx do
      page = %{id: ctx.workflow.id, token: nil, actor: ctx.master, site_id: ctx.site.id}
      live = %{ctx.workflow | live_version_id: Ash.UUID.generate(), state: :active}

      heard = fn workflow, was, from ->
        %Phoenix.Socket.Broadcast{
          event: "updated",
          payload: %{data: workflow, changeset: %{data: was}, from: from}
        }
      end

      other = spawn(fn -> :ok end)

      {{overlay, paused}, []} =
        MishkaAutomation.Test.Case.queries(fn ->
          {:ok, overlay} = Document.overlay(heard.(live, ctx.workflow, other), %{run: nil}, page)
          paused = %{live | state: :paused}
          {overlay, Document.overlay(heard.(paused, live, other), overlay, page)}
        end)

      assert paused == :ignore
      assert_received :kind_restage
      refute_received :kind_restage

      # A draft saved outside the session of the page that edits.
      ahead = live.draft_revision + 1
      {:ok, outside} = Document.overlay({:automation_newer_draft, ahead}, overlay, page)
      assert_received :kind_restage
      {:ok, _same} = Document.overlay({:automation_newer_draft, ahead}, outside, page)
      refute_received :kind_restage

      # What an open page hears of the drafts others save, an agent in its own session too: the one
      # that leaves the live version and the one that comes back to it, with no query of its own.
      drafts =
        for {url, number} <- [{"two", 1}, {"three", 2}, {"one", 3}, {"four", 4}] do
          draft =
            put_in(
              live.draft,
              ["steps", Access.at(0), "settings", "url"],
              "https://a.example/" <> url
            )

          %{live | draft: draft, draft_revision: live.draft_revision + number}
        end

      {read, []} =
        MishkaAutomation.Test.Case.queries(fn ->
          Enum.map_reduce(drafts, {overlay, live}, fn draft, {overlay, was} ->
            next =
              case Document.overlay(heard.(draft, was, other), overlay, page) do
                {:ok, next} -> next
                :ignore -> overlay
              end

            {restaged?(), {next, draft}}
          end)
        end)

      assert {[true, false, true, true], _last} = read

      # The page that published reads the stage itself.
      {:ok, _own} = Document.overlay(heard.(live, ctx.workflow, self()), %{run: nil}, page)
      refute_received :kind_restage
    end
  end

  defp restaged? do
    receive do
      :kind_restage -> true
    after
      0 -> false
    end
  end

  defp moved(ctx, action, args),
    do: {:ok, _done} = MishkaAutomation.Scope.update(stored(ctx), action, args, ctx.master)

  # The stage once the page has answered the message and its own read came back.
  defp followed(view) do
    settle(view)
    render_async(view)
    stage(view)
  end

  defp stage(view) do
    [pill, button] =
      for selector <- ["#pb-kind-stage-pill", "#pb-kind-stage-main"] do
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query(selector)
        |> LazyHTML.text()
        |> unmarked()
        |> String.trim()
      end

    {pill, button}
  end

  # A page that watches publishes and tries nothing, and says why.
  defp waits?(view) do
    assert has_element?(view, "#pb-kind-stage-main[disabled]")
    view |> element("#pb-kind-preview") |> render_click()
    assert refused?(view)
    refute has_element?(view, "#pb-kind-window")
    true
  end

  # A window of the top bar opened on a page that watches, and sent if this builder opens it there:
  # refused with the reason either way.
  defp sent(view, key, selector, values) do
    render_click(view, "kind_action", %{"key" => key})

    if has_element?(view, selector),
      do: view |> element(selector) |> render_submit(%{"form" => values})

    assert refused?(view)
    render_click(view, "close_window", %{})
  end

  defp refused?(view), do: unmarked(render(view)) =~ "You are editing this in another tab."
end
