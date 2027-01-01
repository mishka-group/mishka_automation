# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.AssistantPageDetailsTest do
  @moduledoc """
  The assistant of the page editor and the title, the description and the share picture of the page (#412):
  they go into the page's draft as the person who asks, a visitor sees none of it before a publish, and
  what stood there comes back with one press, but for what a person changed since.
  """
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.AI.Assistant
  alias MishkaAutomation.{AssistantMessage, Scope}
  alias MishkaAutomation.Builder.PageDetails
  alias MishkaAutomation.Hub.{Caller, Catalog}
  alias MishkaAutomation.Test.{AI, AssistantPage}
  alias MishkaCmsBuilder.EditorSession
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Runtime.Authoring.Drafts
  alias MishkaCmsCore.Runtime.{Page, Seo}

  @page "admin:dashboard:runtime:page"

  setup :automation_site

  setup ctx do
    stand_in = AI.stand_in!()
    AI.provider!(stand_in, opts(ctx))
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")

    page =
      create_page!(
        site_id: ctx.site.id,
        title: "Shop",
        description: "We sell mugs.",
        template: ~s(<div id="root"><h1>Shop</h1></div>)
      )

    editor = create_user_with_permissions!([@page], site_id: ctx.site.id)
    %{stand_in: stand_in, page: page, editor: editor}
  end

  defp person(%{who: :master}), do: create_user_with_permissions!(["admin:dashboard:*"])
  defp person(ctx), do: ctx.editor

  defp sets(ctx, input),
    do: AI.expect_call(ctx.stand_in, {:tool_call, "page-details", %{"input" => input}})

  defp answered(ctx, document, text, person) do
    AI.expect_call(ctx.stand_in, {:text, "It is done."})
    assert {:ok, %{run_id: "" <> run_id}} = Assistant.ask(document, text, person)
    drain()
    AssistantMessage.of_run(run_id, ctx.site.id)
  end

  defp draft(document, person) do
    {:ok, %{draft_id: draft_id}} = EditorSession.fetch(document.token)
    {:ok, draft} = Drafts.get("page", draft_id, person)
    draft
  end

  defp live(ctx), do: Ash.get!(Page, ctx.page.id, action: :master_get, authorize?: false)
  defp tag(record, id), do: record.seo_tags |> Seo.stored_tags() |> Seo.tag_value(id)

  for who <- [:site_admin, :master] do
    @tag who: who
    test "a #{who} sets all three on a page nobody changed yet, and takes them back", ctx do
      media =
        create_media!(
          site_id: ctx.site.id,
          name: "tree.webp",
          type: :images,
          description: "A tree",
          relative_path: "/uploads/#{ctx.site.id}/media/tree.webp"
        )

      person = person(ctx)
      document = AssistantPage.open_page!(ctx.page, person)

      sets(ctx, %{
        "title" => "Mugs and bowls",
        "description" => "Handmade in Bergen.",
        "picture" => "media:#{media.id}"
      })

      answer = answered(ctx, document, "Better title, description and share picture.", person)
      assert %{state: :done, tried: [], drafts: [%{"draft_id" => draft_id}]} = answer

      assert [title, description, picture] = Enum.map(answer.changed, &unmarked/1)
      assert title == ~s(Set the title of the page to "Mugs and bowls".)
      assert description == ~s(Set the description of the page to "Handmade in Bergen.".)
      assert picture == ~s(Set the share picture of the page to "A tree".)

      draft = draft(document, person)
      assert draft.id == draft_id
      assert %{title: "Mugs and bowls", description: "Handmade in Bergen."} = draft
      assert tag(draft, "og:image") == media.relative_path
      assert %{title: "Shop", description: "We sell mugs."} = live(ctx)
      assert {:ok, %{dirty?: false}} = EditorSession.fetch(document.token)

      assert :ok = PageDetails.take_back(answer, draft_id, person)
      draft = draft(document, person)
      assert %{title: "Shop", description: "We sell mugs."} = draft
      assert tag(draft, "og:image") == nil

      answer = AssistantMessage.of_run(answer.run_id, ctx.site.id)
      assert [%{"taken_back" => true}] = answer.drafts
      assert {:error, _gone} = PageDetails.take_back(answer, draft_id, person)
    end
  end

  test "a field that a person changed since stays, and the rest is taken back", ctx do
    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    sets(ctx, %{"title" => "Mugs", "description" => "Handmade."})
    answer = answered(ctx, document, "Shorter words.", ctx.editor)

    draft = draft(document, ctx.editor)
    {:ok, _} = Scope.update(draft, :update, %{title: "My own title"}, ctx.editor)
    assert :ok = PageDetails.take_back(answer, draft.id, ctx.editor)

    assert %{title: "My own title", description: "We sell mugs."} = draft(document, ctx.editor)
  end

  test "two writes of one answer are taken back to what stood before the first", ctx do
    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    sets(ctx, %{"title" => "Mugs"})
    sets(ctx, %{"title" => "Mugs and bowls"})
    answer = answered(ctx, document, "A better title.", ctx.editor)

    assert [%{"before" => %{"title" => "Shop"}} = entry] = answer.drafts
    assert :ok = PageDetails.take_back(answer, entry["draft_id"], ctx.editor)
    assert draft(document, ctx.editor).title == "Shop"
  end

  test "a title the page has for search engines changes with it, one made of variables does not",
       ctx do
    for {stored, left} <- [{"Old", "Mugs"}, {"{{page.title}} · Us", "{{page.title}} · Us"}] do
      page =
        create_page!(
          site_id: ctx.site.id,
          title: "Shop",
          seo_tags: [%{"tag" => "title", "attrs" => %{}, "content" => stored}]
        )

      document = AssistantPage.open_page!(page, ctx.editor)
      sets(ctx, %{"title" => "Mugs"})
      assert %{state: :done} = answered(ctx, document, "Call it Mugs.", ctx.editor)
      assert %{title: "Mugs"} = draft = draft(document, ctx.editor)
      assert tag(draft, "title") == left
    end
  end

  test "what stands already, an address and another site's picture change nothing, and the model reads why",
       ctx do
    elsewhere = create_media!(site_id: create_site!().id, name: "a.webp", type: :images)
    document = AssistantPage.open_page!(ctx.page, ctx.editor)

    for {given, why} <- [
          {%{"title" => "Shop"}, "It stands so already"},
          {%{"picture" => "https://elsewhere.test/a.png"}, "never by its file's name"},
          {%{"picture" => "media:#{elsewhere.id}"}, "is no picture of this site"}
        ] do
      sets(ctx, given)
      answer = answered(ctx, document, "Set it.", ctx.editor)
      assert %{changed: [], drafts: [], tried: [_what, "" <> _why]} = answer

      AI.assert_asked(ctx.stand_in)
      assert JSON.encode!(AI.assert_asked(ctx.stand_in).body) =~ why
    end
  end

  test "it is the page editor's alone: no agent of the hub and no workflow is offered it", ctx do
    for origin <- [nil, %{run_id: Ash.UUIDv7.generate()}] do
      {:ok, caller} =
        Caller.builder(%{
          user: ctx.admin,
          site_id: ctx.site.id,
          group: "all",
          read_only: false,
          origin: origin
        })

      refute "page.details" in Enum.map(Catalog.for(caller, "all"), & &1.name)
    end
  end
end
