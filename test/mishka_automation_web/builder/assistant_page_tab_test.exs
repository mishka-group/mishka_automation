# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.AssistantPageTabTest do
  @moduledoc """
  The Assistant tab in the page editor (#327), on the editor's own page with a scripted model, as a
  site admin and as a master: the same talk as on a workflow, about the page they have open.
  """
  # serve_localhost!/1 caches the master site, and the tab asks from the editor's page.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import MishkaCmsCore.Test.Text

  alias MishkaAutomation.AI.Hooks
  alias MishkaAutomation.Hub.Rules
  alias MishkaAutomation.{Scope, Wait}
  alias MishkaAutomation.Test.{AI, AssistantPage}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.EditorSession
  alias MishkaCmsBuilder.States.EditorSessionState
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Runtime.Authoring.{Drafts, Tree}
  alias MishkaCmsCore.Runtime.Authoring.Tree.Serializer

  @box "[data-testid=assistant-tab] form"
  @newest "[data-testid=assistant-message][data-role=assistant]:last-of-type"

  setup :serve_localhost!

  setup %{site: site} = ctx do
    if ctx[:installed] != false,
      do: :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")

    master = create_admin("assistant-page-master@example.com")
    AdminSite.keep(master, site.id)

    admin =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:runtime:page"],
        site_id: site.id
      )

    if ctx[:project] != false, do: create_project!([], actor: master, tenant: site.id)

    stand_in = AI.stand_in!()
    AI.provider!(stand_in, actor: admin, tenant: site.id)
    on_exit(&AssistantPage.close_all/0)

    {:ok, tree} = Tree.parse(~s(<div id="root"><h1>Contact Us</h1><p>Say hello</p></div>))
    {:ok, template} = Serializer.to_heex(tree)

    %{
      admin: admin,
      master: master,
      stand_in: stand_in,
      page: create_page!(site_id: site.id, template: template)
    }
  end

  defp sign_in(person), do: build_conn_for_host() |> log_in(person)

  defp tab(person, page) do
    {:ok, view, _html} =
      person
      |> sign_in()
      |> live("/admin/dashboard/runtime/builder/page/#{page.id}")

    render_async(view)
    view |> element("#pb-rail-assistant") |> render_click()
    settled(view)
  end

  defp said(view, id), do: said_of(view, "#{@newest} [data-testid=#{id}]")

  defp said_of(view, selector) do
    view
    |> element(selector)
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
    |> unmarked()
  end

  defp session(page) do
    Enum.find_value(EditorSessionState.tokens(), fn token ->
      case EditorSession.fetch(token) do
        {:ok, %{resource_id: id} = session} when id == page.id -> session
        _another -> nil
      end
    end)
  end

  # The ids of the page's heading and of its words.
  defp heading(page) do
    tree = session(page).tree
    node = Enum.find(Tree.walk(tree), &(&1.tag == "h1"))
    [words | _more] = Tree.children(tree, node.id)
    {node.id, words.id}
  end

  defp rewords(ctx, text) do
    {_heading, words} = heading(ctx.page)

    AI.expect_call(
      ctx.stand_in,
      {:tool_call, "builder-document-apply",
       %{
         "input" => %{
           "source" => "page",
           "id" => ctx.page.id,
           "label" => "A new heading",
           "ops" => [%{"kind" => "set_text", "node_id" => words, "text" => text}]
         }
       }}
    )
  end

  defp asked!(view, text) do
    view |> form(@box, %{"form" => %{"text" => text}}) |> render_submit()
    settled(view)
    drain()
    settled(view)
  end

  for who <- [:admin, :master] do
    describe "#{who}" do
      @describetag who: who

      test "asks for a change, reads it in words, finds it and takes it back", ctx do
        view = tab(ctx[ctx.who], ctx.page)
        assert has_element?(view, "[data-testid=assistant-empty]", "Say what should be different")
        refute has_element?(view, "[data-testid=assistant-tab]", "workflow")

        rewords(ctx, "Talk to us")
        AI.expect_call(ctx.stand_in, {:text, "The heading is warmer now."})
        asked!(view, "Make the heading warmer.")

        assert has_element?(view, "#{@newest}[data-state=done]", "The heading is warmer now.")

        assert said(view, "assistant-changed") =~
                 ~s(Changed the words "Contact Us" to "Talk to us".)

        assert said(view, "assistant-revision") =~ "r1"
        assert said(view, "assistant-changed") =~ "1 change"
        assert has_element?(view, "[data-testid=assistant-revisions]", "1 revision")
        assert said(view, "assistant-next") =~ "publish it when it is right"
        refute has_element?(view, "[data-testid=assistant-try]")
        assert render(view) =~ "Talk to us"

        view
        |> element("[data-testid=assistant-changed] li:nth-child(1) button")
        |> render_click()

        {id, _words} = heading(ctx.page)
        assert session(ctx.page).selection == id
        assert has_element?(settled(view), "[data-testid=assistant-about]", "Talk to us")

        view |> element("[data-testid=assistant-undo]") |> render_click()
        assert Serializer.serialize(session(ctx.page).tree) =~ "Contact Us"
        assert has_element?(settled(view), "[data-testid=assistant-undone]")

        # Done again by the editor's own Redo, and back once more.
        {:ok, _again} = EditorSession.redo(session(ctx.page).token)
        assert has_element?(settled(view), "[data-testid=assistant-undo]")
        {:ok, _back} = EditorSession.undo(session(ctx.page).token)
        settled(view)

        # A page opened later has no history to tell it from: the talk itself does.
        AssistantPage.close_all()
        view = tab(ctx[ctx.who], ctx.page)
        assert has_element?(view, "[data-testid=assistant-changed]", "Taken back")
        assert has_element?(view, "[data-testid=assistant-revisions]", "1 revision")
        refute has_element?(view, "[data-testid=assistant-tab]", "Applied to the draft")
      end
    end
  end

  describe "the pictures of the media library" do
    setup ctx do
      pictures =
        for {name, words} <- [{"tree", "A tree with lights"}, {"wreath", "A green wreath"}] do
          create_media!(
            site_id: ctx.site.id,
            name: name,
            type: :images,
            description: words,
            relative_path: "/uploads/#{ctx.site.id}/media/#{name}.webp"
          )
        end

      person =
        create_user_with_permissions!(
          ["admin:dashboard:runtime:page", "admin:dashboard:runtime:media"],
          site_id: ctx.site.id
        )

      %{pictures: pictures, person: person}
    end

    defp finds(ctx, words) do
      AI.expect_call(
        ctx.stand_in,
        {:tool_call, "media-find", %{"input" => %{"words" => words}}}
      )
    end

    test "a question shows them small, and a press on one is the answer", ctx do
      [tree, wreath] = ctx.pictures
      view = tab(ctx.person, ctx.page)
      finds(ctx, "christmas")
      AI.expect_call(ctx.stand_in, {:text, "This media:#{tree.id} or media:#{wreath.id}?"})
      asked!(view, "Add a Christmas picture.")

      assert has_element?(view, @newest, "This A tree with lights or A green wreath?")
      refute has_element?(view, "[data-testid=assistant-tab]", tree.id)
      assert has_element?(view, "[data-testid=assistant-picture]", "A tree with lights")

      for _call <- 1..2, do: AI.assert_asked(ctx.stand_in)
      AI.expect_call(ctx.stand_in, {:text, "Fine."})

      view
      |> element("[data-testid=assistant-picture]", "A green wreath")
      |> render_click()

      settled(view)
      drain()
      settled(view)

      assert has_element?(
               view,
               "[data-testid=assistant-message][data-role=person]",
               "Use this picture: A green wreath"
             )

      assert JSON.encode!(AI.assert_asked(ctx.stand_in).body) =~
               "The picture they picked is media:#{wreath.id}"

      # The question is answered: its pictures stay to read, and no press asks again.
      refute has_element?(view, "[data-testid=assistant-picture]:not([disabled])")
    end

    test "when none fits, one press opens the library beside the page", ctx do
      view = tab(ctx.person, ctx.page)
      finds(ctx, "submarine")
      AI.expect_call(ctx.stand_in, {:text, "No picture of a submarine is there."})
      asked!(view, "Add a picture of a submarine.")

      refute has_element?(view, "[data-testid=assistant-picture]")
      view |> element("[data-testid=assistant-library]") |> render_click()
      assert has_element?(settled(view), "#pb-assets")
    end
  end

  test "a new title is told with its own Take it back, and one press puts the old one there",
       ctx do
    view = tab(ctx.admin, ctx.page)

    AI.expect_call(
      ctx.stand_in,
      {:tool_call, "page-details", %{"input" => %{"title" => "Mugs by the sea"}}}
    )

    AI.expect_call(ctx.stand_in, {:text, "The title is new."})
    asked!(view, "Call the page Mugs by the sea.")

    assert has_element?(view, "[data-testid=assistant-changed]", "Mugs by the sea")
    view |> element("[data-testid=assistant-draft-undo]") |> render_click()

    settled(view)
    assert has_element?(view, "[data-testid=assistant-draft-back]")
    refute has_element?(view, "[data-testid=assistant-draft-undo]")
  end

  test "a change of the layout has a link to its draft and its own Take it back", ctx do
    layout =
      create_layout!(site_id: ctx.site.id, name: "main", template: "<div>{@inner_content}</div>")

    view = tab(ctx.master, ctx.page)

    AI.expect_call(
      ctx.stand_in,
      {:tool_call, "builder-document-apply",
       %{
         "input" => %{
           "source" => "layout",
           "id" => layout.id,
           "label" => "A link",
           "ops" => [
             %{"kind" => "insert", "index" => 0, "template" => ~s(<a href="/shop">Shop</a>)}
           ]
         }
       }}
    )

    AI.expect_call(ctx.stand_in, {:text, "The link is in the layout."})
    asked!(view, "Add a link to the shop to the menu.")

    [draft] = Drafts.list("layout", layout, ctx.master)
    assert draft.template =~ "/shop"
    link = view |> element("[data-testid=assistant-draft-open]") |> render()
    assert link =~ "builder/layout/#{layout.id}?draft_id=#{draft.id}"

    view |> element("[data-testid=assistant-draft-undo]") |> render_click()
    settled(view)
    assert has_element?(view, "[data-testid=assistant-draft-back]")
    refute has_element?(view, "[data-testid=assistant-draft-open]")
    assert Drafts.list("layout", layout, ctx.master) == []
  end

  test "a starter is written after what stands in the box, and sends nothing", ctx do
    view = tab(ctx.admin, ctx.page)
    chip = element(view, "[data-testid=assistant-chip]", "Make it responsive")
    view |> form(@box, %{"form" => %{"text" => "The hero is dull."}}) |> render_change()

    # Only the starter is sent: a text the button was drawn with is older than what was typed since.
    refute render(chip) =~ "The hero is dull"
    render_click(chip)

    assert has_element?(
             view,
             "[data-testid=assistant-box]",
             "The hero is dull. Make it responsive"
           )

    refute has_element?(view, "[data-testid=assistant-message]")
  end

  test "a message is about the element chosen, by its tag, until a press means all of the page",
       ctx do
    view = tab(ctx.admin, ctx.page)
    {id, _words} = heading(ctx.page)
    {:ok, _session} = EditorSession.select(session(ctx.page).token, id)
    assert has_element?(settled(view), "[data-testid=assistant-about]", "<h1>")
    AI.expect_call(ctx.stand_in, {:text, "It is the first heading."})
    asked!(view, "What is this?")

    assert has_element?(view, "[data-testid=assistant-message][data-role=person]", "<h1>")
    assert has_element?(view, @newest, "<h1>")

    view |> element("#assistant-whole") |> render_click()
    refute has_element?(view, "[data-testid=assistant-about]")
  end

  test "the advanced settings name the model, and lead who may to where it is set", ctx do
    view = tab(ctx.admin, ctx.page)
    settings = ~s([data-testid=assistant-model-set][href*="settings?section=models"])
    assert has_element?(view, "[data-testid=assistant-connected][data-state=connected]")
    assert has_element?(view, "[data-testid=assistant-head]", "edits this page")
    assert has_element?(view, settings)
    AssistantPage.close_all()

    writer =
      create_user_with_permissions!(
        ["admin:dashboard:automation:workflow", "admin:dashboard:runtime:page"],
        site_id: ctx.site.id
      )

    view = tab(writer, ctx.page)
    assert has_element?(view, "[data-testid=assistant-model]", "can pick another")
    refute has_element?(view, settings)
  end

  test "on Published it says to switch to Draft, and has no box", ctx do
    view = tab(ctx.admin, ctx.page)
    {:ok, _session} = EditorSession.set_stage(session(ctx.page).token, :published)
    settled(view)

    assert has_element?(view, "[data-testid=assistant-tab]", "Switch to Draft")
    refute has_element?(view, @box)
  end

  test "both tabs of one page may ask, and Published pressed in one takes the box from both",
       ctx do
    first = tab(ctx.admin, ctx.page)
    second = tab(ctx.admin, ctx.page)
    settled(first)
    for view <- [first, second], do: assert(has_element?(view, @box))

    render_click(first, "set_stage", %{"stage" => "published"})
    settled(second)
    settled(first)

    for view <- [first, second] do
      refute has_element?(view, @box)
      assert has_element?(view, "[data-testid=assistant-held]", "Switch to Draft")
    end

    render_click(second, "set_stage", %{"stage" => "draft"})
    settled(first)
    settled(second)
    for view <- [first, second], do: assert(has_element?(view, @box))
  end

  test "on Published nothing is kept and no model is asked, the Audit's Fix too", ctx do
    view = tab(ctx.admin, ctx.page)
    {:ok, session} = EditorSession.set_stage(session(ctx.page).token, :published)
    test = self()

    :sys.replace_state(view.pid, fn state ->
      wish = %{text: "Fix this.", node_id: nil, reason: :audit}
      send(test, {:taken, Hooks.AssistantTab.take(session, wish, ctx.admin)})
      state
    end)

    assert_received {:taken, {:error, sentence}}
    assert sentence =~ "Switch to Draft"
    drain()
    refute_received {:ai_stand_in, _port, _seen}
    settled(view)
    refute has_element?(view, "[data-testid=assistant-message]")
  end

  describe "a change that asks a person first" do
    setup ctx do
      {:ok, _rule} =
        Rules.add(ctx.admin, ctx.site.id, %{tool: "builder:document:apply", cap: :ask})

      :ok
    end

    defp press(view, answer),
      do: view |> element("[data-testid=assistant-card-#{answer}]") |> render_click()

    # Somebody who edits pages and has no right in Automation.
    defp page_editor(ctx),
      do: create_user_with_permissions!(["admin:dashboard:runtime:page"], site_id: ctx.site.id)

    defp open_card(ctx) do
      Wait
      |> Ash.Query.for_read(:deck_waiting, %{}, actor: ctx.admin, tenant: ctx.site.id)
      |> Ash.read_one!()
    end

    # Every page hears what the run did.
    defp goes_on(views) do
      drain()
      Enum.each(views, &settled/1)
    end

    for who <- [:admin, :master] do
      @tag who: who
      test "#{who}: a yes in the talk of a page that was loaded again changes that page", ctx do
        person = ctx[ctx.who]
        view = tab(person, ctx.page)
        rewords(ctx, "Talk to us")
        asked!(view, "Make the heading warmer.")

        assert said_of(view, "[data-testid=assistant-card]") =~ "Let the assistant use"
        assert has_element?(view, "#{@newest}[data-state=working]", "goes on after the answer")
        assert has_element?(view, "[data-testid=assistant-card-open]")
        refute has_element?(view, "[data-testid=assistant-card-who]")

        GenServer.stop(view.pid)
        view = tab(person, ctx.page)
        AI.expect_call(ctx.stand_in, {:text, "The heading is warmer now."})
        press(view, "yes")
        refute has_element?(view, "[data-testid=assistant-card]")
        goes_on([view])

        assert has_element?(view, "#{@newest}[data-state=done]", "The heading is warmer now.")
        assert said(view, "assistant-changed") =~ "1 change"
        assert render(view) =~ "Talk to us"
        assert has_element?(view, "[data-testid=assistant-undo]")
      end
    end

    test "a no in one tab is heard in the other, and the answer says who said it", ctx do
      [view, other] = for _tab <- 1..2, do: tab(ctx.admin, ctx.page)
      rewords(ctx, "Talk to us")
      asked!(view, "Make the heading warmer.")
      assert has_element?(settled(other), "[data-testid=assistant-card-no]")

      AI.expect_call(ctx.stand_in, {:text, "I left the heading as it is."})
      press(view, "no")
      goes_on([view, other])

      for tab <- [view, other] do
        refute has_element?(tab, "[data-testid=assistant-card]")
        assert has_element?(tab, "#{@newest}[data-state=stopped]", "I left the heading as it is.")
        assert said_of(tab, @newest) =~ "said no, so this was not done"
      end

      assert Serializer.serialize(session(ctx.page).tree) =~ "Contact Us"
    end

    test "a new component is seen before the yes, in the talk and in Decisions", ctx do
      view = tab(ctx.master, ctx.page)

      AI.expect_call(
        ctx.stand_in,
        {:tool_call, "components-add",
         %{
           "input" => %{
             "name" => "opening-hours",
             "description" => "When the shop is open.",
             "template" => ~s(<section><h3>{@title}</h3></section>),
             "attributes" => [%{"name" => "title", "default" => "Open today"}]
           }
         }}
      )

      asked!(view, "Make a component of our opening hours.")
      card = open_card(ctx)
      {:ok, deck, _html} = ctx.master |> sign_in() |> live(Routes.decisions_path(card.id))

      for page <- [settled(view), deck] do
        render_async(page)
        assert has_element?(page, "[data-testid=new-component-markup]", "<h3>{@title}</h3>")
        assert has_element?(page, "[data-testid=new-component-takes]", "title")
        frame = page |> element("[data-testid=new-component-preview]") |> render()
        assert frame =~ "Open today"
        assert frame =~ ~s(sandbox="allow-scripts")
      end
    end

    test "who may not answer reads who it waits for, and a yes in Decisions goes on for both",
         ctx do
      view = ctx |> page_editor() |> tab(ctx.page)
      rewords(ctx, "Talk to us")
      watcher = ctx |> page_editor() |> tab(ctx.page)
      asked!(view, "Make the heading warmer.")

      assert has_element?(view, "[data-testid=assistant-card-yes]")
      refute has_element?(view, "[data-testid=assistant-card-open]")
      settled(watcher)
      assert has_element?(watcher, "[data-testid=assistant-card-who]")
      refute has_element?(watcher, "[data-testid=assistant-card-yes]")

      card = open_card(ctx)
      AI.expect_call(ctx.stand_in, {:text, "The heading is warmer now."})

      assert {:ok, _} =
               Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, ctx.admin)

      goes_on([view, watcher])

      for tab <- [view, watcher] do
        refute has_element?(tab, "[data-testid=assistant-card]")
        assert has_element?(tab, "#{@newest}[data-state=done]", "The heading is warmer now.")
      end

      assert render(view) =~ "Talk to us"
    end
  end

  test "another page of the same editor has a talk of its own", ctx do
    view = tab(ctx.admin, ctx.page)
    AI.expect_call(ctx.stand_in, {:text, "It greets the reader."})
    asked!(view, "What does it say?")
    assert has_element?(view, @newest, "It greets the reader.")

    other =
      create_page!(site_id: ctx.site.id, template: ~s(<div id="root"><h1>Prices</h1></div>))

    view = tab(ctx.admin, other)
    refute has_element?(view, @newest)
    assert has_element?(view, "[data-testid=assistant-empty]")
  end

  @tag project: false
  test "a site with no project is told to make one, and what was typed stays", ctx do
    view = tab(ctx.master, ctx.page)
    asked!(view, "Make the heading warmer.")

    assert has_element?(view, @box, "Make a project first")
    assert has_element?(view, "[data-testid=assistant-box]", "Make the heading warmer.")
    refute has_element?(view, @newest)
  end

  @tag installed: false
  test "a site without Automation has no assistant of ours in its page editor", ctx do
    view = tab(ctx.master, ctx.page)
    refute has_element?(view, "[data-testid=assistant-tab]")
  end
end
