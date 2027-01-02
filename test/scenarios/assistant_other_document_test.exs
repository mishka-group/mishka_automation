# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.AssistantOtherDocumentTest do
  @moduledoc """
  The assistant of the page editor and what is beside the open page (#412): a layout or another page is
  changed in a draft of its own, under the right of the person who asks. The live record stays as it is,
  the open page gets no undo step, and "Take it back" stands for that draft alone.
  """
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.AI.Assistant
  alias MishkaAutomation.AI.Assistant.Card
  alias MishkaAutomation.AssistantMessage
  alias MishkaAutomation.Builder.OtherDocument
  alias MishkaAutomation.Hub.Rules
  alias MishkaAutomation.Test.{AI, AssistantPage}
  alias MishkaCmsBuilder.EditorSession
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Runtime.Authoring.{Drafts, Section}
  alias MishkaCmsCore.Runtime.Authoring.Tree.Serializer
  alias MishkaCmsCore.Runtime.{Layout, Page}

  @page "admin:dashboard:runtime:page"
  @layout "admin:dashboard:runtime:layout"

  setup :automation_site

  setup ctx do
    stand_in = AI.stand_in!()
    AI.provider!(stand_in, opts(ctx))
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")

    layout =
      create_layout!(
        site_id: ctx.site.id,
        name: "main",
        template: ~s(<div><nav><a href="/">Home</a></nav>{@inner_content}</div>)
      )

    page =
      create_page!(
        site_id: ctx.site.id,
        title: "Shop",
        layout_id: layout.id,
        template: ~s(<div><h1>Shop</h1></div>)
      )

    %{
      stand_in: stand_in,
      layout: layout,
      page: page,
      editor: create_user_with_permissions!([@page, @layout], site_id: ctx.site.id)
    }
  end

  defp person(%{who: :master}), do: create_user_with_permissions!(["admin:dashboard:*"])
  defp person(ctx), do: ctx.editor

  defp adds(ctx, kind, id, html) do
    AI.expect_call(
      ctx.stand_in,
      {:tool_call, "builder-document-apply",
       %{
         "input" => %{
           "source" => kind,
           "id" => id,
           "label" => "A link",
           "ops" => [%{"kind" => "insert", "index" => 0, "template" => html}]
         }
       }}
    )
  end

  defp reads(ctx, kind, id) do
    AI.expect_call(
      ctx.stand_in,
      {:tool_call, "builder-document-read", %{"input" => %{"source" => kind, "id" => id}}}
    )
  end

  defp answered(ctx, document, person, text \\ "Add a link to the menu.") do
    AI.expect_call(ctx.stand_in, {:text, "It is done."})
    assert {:ok, %{run_id: "" <> run_id}} = Assistant.ask(document, text, person)
    drain()
    again(ctx, run_id)
  end

  defp again(ctx, run_id), do: AssistantMessage.of_run(run_id, ctx.site.id)

  defp draft(%{"kind" => kind, "draft_id" => id}, person) do
    {:ok, draft} = Drafts.get(kind, id, person)
    draft
  end

  defp live(resource, id), do: Ash.get!(resource, id, action: :master_get, authorize?: false)

  # What the tools answered, as the model read it in the last of its `calls` calls.
  defp told(ctx, calls) do
    %{body: body} = List.last(for _call <- 1..calls, do: AI.assert_asked(ctx.stand_in))

    for %{"content" => [_ | _] = content} <- body["messages"],
        %{"type" => "tool_result", "content" => told} <- content do
      case told do
        [%{"text" => text} | _more] -> text
        text -> text
      end
    end
  end

  for who <- [:site_admin, :master] do
    @tag who: who
    test "a #{who} changes the menu of the layout in its own draft, and takes it back", ctx do
      %{layout: layout} = ctx
      person = person(ctx)
      document = AssistantPage.open_page!(ctx.page, person)
      adds(ctx, "layout", layout.id, ~s(<a href="/shop">Shop</a>))

      answer = answered(ctx, document, person)
      assert %{state: :done, tried: [], step_ids: [], drafts: [entry]} = answer
      assert %{"kind" => "layout", "name" => "main"} = entry
      assert [line] = Enum.map(answer.changed, &unmarked/1)
      assert line =~ ~s(In the layout "main": )

      assert draft(entry, person).template =~ "/shop"
      assert live(Layout, layout.id).template == layout.template
      assert {:ok, %{dirty?: false, past: []}} = EditorSession.fetch(document.token)

      assert :ok = OtherDocument.take_back(answer, entry["draft_id"], person)
      assert {:error, _gone} = Drafts.get("layout", entry["draft_id"], person)

      answer = again(ctx, answer.run_id)
      assert [%{"taken_back" => true}] = answer.drafts
      assert {:error, _gone} = OtherDocument.take_back(answer, entry["draft_id"], person)
    end
  end

  test "another page is changed the same way", ctx do
    other = create_page!(site_id: ctx.site.id, title: "About", template: "<div><p>Us</p></div>")
    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    adds(ctx, "page", other.id, ~s(<a href="/shop">Shop</a>))

    answer = answered(ctx, document, ctx.editor, "Link to the shop from the page About.")
    assert %{drafts: [%{"kind" => "page", "name" => "About"} = entry]} = answer
    assert hd(Enum.map(answer.changed, &unmarked/1)) =~ ~s(On the page "About": )
    assert draft(entry, ctx.editor).template =~ "/shop"
    assert live(Page, other.id).template == other.template
  end

  test "the next message goes on in the same draft, and each is taken back by itself", ctx do
    %{layout: %{id: id}, editor: editor} = ctx
    document = AssistantPage.open_page!(ctx.page, editor)

    adds(ctx, "layout", id, ~s(<a href="/shop">Shop</a>))
    first = answered(ctx, document, editor)
    adds(ctx, "layout", id, ~s(<a href="/blog">Blog</a>))
    second = answered(ctx, document, editor)

    assert [%{"draft_id" => draft_id} = entry] = first.drafts
    assert [%{"draft_id" => ^draft_id}] = second.drafts
    assert %{template: both} = draft(entry, editor)
    assert both =~ "/shop" and both =~ "/blog"

    assert {:error, _changed_since} = OtherDocument.take_back(first, draft_id, editor)
    assert :ok = OtherDocument.take_back(second, draft_id, editor)
    assert %{template: one} = draft(entry, editor)
    assert one =~ "/shop" and not (one =~ "/blog")
    assert :ok = OtherDocument.take_back(first, draft_id, editor)
    assert {:error, _gone} = Drafts.get("layout", draft_id, editor)
  end

  test "two edits of one answer are one draft, taken back whole", ctx do
    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    adds(ctx, "layout", ctx.layout.id, ~s(<a href="/shop">Shop</a>))
    adds(ctx, "layout", ctx.layout.id, ~s(<a href="/blog">Blog</a>))

    assert %{drafts: [entry], changed: [_one, _two]} =
             answer = answered(ctx, document, ctx.editor)

    assert :ok = OtherDocument.take_back(answer, entry["draft_id"], ctx.editor)
    assert {:error, _gone} = Drafts.get("layout", entry["draft_id"], ctx.editor)
  end

  test "the ids a read told are the ones of the next call, and no session is left", ctx do
    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    reads(ctx, "layout", ctx.layout.id)
    adds(ctx, "layout", ctx.layout.id, ~s(<a href="/shop">Shop</a>))
    reads(ctx, "layout", ctx.layout.id)
    answered(ctx, document, ctx.editor)

    [first, _applied, second] = Enum.map(told(ctx, 4), &ids/1)
    assert first != []
    assert first -- second == []
    assert MishkaCmsBuilder.States.EditorSessionState.tokens() == [document.token]
  end

  defp ids(text), do: ~r/data-node-id=\\?"(\w+)/ |> Regex.scan(text) |> Enum.map(&List.last/1)

  test "a draft a person has open gets the change there, and what they typed is kept", ctx do
    %{layout: layout, editor: editor} = ctx
    document = AssistantPage.open_page!(ctx.page, editor)
    adds(ctx, "layout", layout.id, ~s(<a href="/shop">Shop</a>))
    assert %{drafts: [entry]} = answered(ctx, document, editor)
    draft = draft(entry, editor)

    {:ok, theirs} =
      EditorSession.open(%{
        section: "layout",
        resource_id: layout.id,
        site_id: ctx.site.id,
        actor_id: editor.id,
        draft_id: draft.id,
        draft_label: draft.label,
        template: Section.template("layout", draft, [])
      })

    {:ok, _typed} =
      EditorSession.apply_op(theirs.token, %{
        "kind" => "insert",
        "index" => 0,
        "template" => "<p>Mine</p>"
      })

    adds(ctx, "layout", layout.id, ~s(<a href="/blog">Blog</a>))
    answer = answered(ctx, document, editor)
    assert heex(theirs.token) =~ "/blog"

    assert :ok = OtherDocument.take_back(answer, draft.id, editor)
    assert %{template: left} = draft(entry, editor)
    assert left =~ "Mine" and not (left =~ "/blog")
    refute heex(theirs.token) =~ "/blog"
  end

  defp heex(token) do
    {:ok, %{tree: tree}} = EditorSession.fetch(token)
    Serializer.serialize(tree)
  end

  test "a draft that was changed since stays", ctx do
    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    adds(ctx, "layout", ctx.layout.id, ~s(<a href="/shop">Shop</a>))
    assert %{drafts: [entry]} = answer = answered(ctx, document, ctx.editor)

    {:ok, _draft} =
      Drafts.autosave(
        "layout",
        ctx.layout,
        "<div>Mine</div>",
        ctx.editor,
        entry["draft_id"],
        nil,
        nil
      )

    assert {:error, _since} = OtherDocument.take_back(answer, entry["draft_id"], ctx.editor)
    assert draft(entry, ctx.editor).template =~ "Mine"
  end

  test "no right to layouts, another site's, one of every site and a component change nothing",
       ctx do
    writer = create_user_with_permissions!([@page], site_id: ctx.site.id)
    elsewhere = create_layout!(site_id: create_site!().id)
    shared = create_layout!(site_id: nil)
    component = create_component!(site_id: ctx.site.id)

    for {person, kind, id} <- [
          {writer, "layout", ctx.layout.id},
          {ctx.editor, "layout", elsewhere.id},
          {ctx.editor, "layout", shared.id},
          {ctx.editor, "component", component.id}
        ] do
      document = AssistantPage.open_page!(ctx.page, person)
      adds(ctx, kind, id, ~s(<a href="/shop">Shop</a>))
      answer = answered(ctx, document, person)
      assert %{changed: [], drafts: [], tried: ["A link", "" <> _why]} = answer
    end
  end

  test "pages and layouts are found by words, each only for who may open its editor", ctx do
    create_page!(site_id: ctx.site.id, title: "About us")
    create_page!(title: "About another site")
    writer = create_user_with_permissions!([@page], site_id: ctx.site.id)

    for {person, layouts} <- [
          {ctx.editor, ["main"]},
          {person(%{who: :master}), ["main"]},
          {writer, []}
        ] do
      document = AssistantPage.open_page!(ctx.page, person)

      for words <- ["about", "main"],
          do:
            AI.expect_call(
              ctx.stand_in,
              {:tool_call, "pages-find", %{"input" => %{"words" => words}}}
            )

      answered(ctx, document, person, "Which pages are there?")
      [about, main] = Enum.map(told(ctx, 3), &JSON.decode!/1)
      assert ["About us"] = Enum.map(about["pages"], & &1["title"])
      assert layouts == Enum.map(main["layouts"], & &1["name"])
    end
  end

  test "a change that asks a person names the layout, and lands after the yes alone", ctx do
    {:ok, _rule} = Rules.add(ctx.admin, ctx.site.id, %{tool: "builder:document:apply", cap: :ask})
    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    adds(ctx, "layout", ctx.layout.id, ~s(<a href="/shop">Shop</a>))

    assert %{state: :working, drafts: []} = answer = answered(ctx, document, ctx.editor)
    assert %{card: card, may?: true} = Card.read(answer, ctx.editor)
    assert card.decision["about"]["link"] =~ ctx.layout.id
    assert Drafts.list("layout", ctx.layout, ctx.editor) == []

    assert {:ok, _answered} = Card.answer(card, :yes, ctx.editor)
    drain()
    assert %{state: :done, drafts: [entry]} = again(ctx, answer.run_id)
    assert draft(entry, ctx.editor).template =~ "/shop"
    assert live(Layout, ctx.layout.id).template == ctx.layout.template
  end
end
