# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.AssistantPagePartsTest do
  @moduledoc """
  The assistant of the page editor with what the site has (#412): a picture of the media library with the
  alt text and the sizes the library gives it, a component by its own call, and the colours of the theme.
  It works with the rights of the person who asks, and an address nobody gave is never placed.
  """
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.AI.Assistant
  alias MishkaAutomation.AI.Skill.EditingPage
  alias MishkaAutomation.AssistantMessage
  alias MishkaAutomation.Test.{AI, AssistantPage}
  alias MishkaCmsBuilder.EditorSession
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Runtime.Authoring.Tree
  alias MishkaCmsCore.Runtime.Authoring.Tree.{Node, Serializer}
  alias MishkaCmsCore.Runtime.Media.Derivatives
  alias MishkaCmsCore.Runtime.{Page, Stylesheet}

  @page "admin:dashboard:runtime:page"
  @media "admin:dashboard:runtime:media"
  @none "00000000-0000-4000-8000-000000000000"

  setup :automation_site

  setup ctx do
    stand_in = AI.stand_in!()
    AI.provider!(stand_in, opts(ctx))
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")

    template =
      ~s(<div id="root"><h1>Our shop</h1><img src="/old.png" alt="Old" width="10" /></div>)

    %{
      stand_in: stand_in,
      page: create_page!(site_id: ctx.site.id, template: template),
      editor: create_user_with_permissions!([@page, @media], site_id: ctx.site.id),
      tree: picture!(ctx.site, "tree.webp", "A Christmas tree with lights")
    }
  end

  defp picture!(site, name, description) do
    create_media!(
      site_id: site.id,
      name: name,
      type: :images,
      description: description,
      dimensions: %{"width" => 1600, "height" => 900},
      relative_path: "/uploads/#{site.id}/media/#{System.unique_integer([:positive])}-#{name}"
    )
  end

  defp person(%{who: :master}), do: create_user_with_permissions!(["admin:dashboard:*"])
  defp person(ctx), do: ctx.editor

  defp calls(ctx, tool, input),
    do: AI.expect_call(ctx.stand_in, {:tool_call, tool, %{"input" => input}})

  defp applies(ctx, label, ops) do
    calls(ctx, "builder-document-apply", %{
      "source" => "page",
      "id" => ctx.page.id,
      "label" => label,
      "ops" => ops
    })
  end

  defp insert(template), do: %{"kind" => "insert", "index" => 0, "template" => template}
  defp says(ctx, text), do: AI.expect_call(ctx.stand_in, {:text, text})

  defp now(document) do
    {:ok, session} = EditorSession.fetch(document.token)
    session
  end

  defp heex(document), do: Serializer.serialize(now(document).tree)
  defp tags(document, tag), do: document |> now() |> Map.fetch!(:tree) |> tagged(tag)
  defp tagged(tree, tag), do: Enum.filter(Tree.walk(tree), &(&1.tag == tag))

  defp answered(ctx, document, text, person, opts \\ []) do
    assert {:ok, %{run_id: "" <> run_id}} = Assistant.ask(document, text, person, opts)
    drain()
    AssistantMessage.of_run(run_id, ctx.site.id)
  end

  defp asked(ctx), do: AI.assert_asked(ctx.stand_in).body
  defp offered(body), do: Enum.map(body["tools"], & &1["name"])

  # The image holds all the library says of `media`, as the editor's own picker writes it.
  defp assert_library(node, media) do
    for {name, value} <- Derivatives.attributes(media),
        do: assert(Node.literal(node, name) == to_string(value))

    assert Node.literal(node, "alt") == media.description
  end

  for who <- [:site_admin, :master] do
    @tag who: who
    test "a #{who}: a banner, then a modern one with a picture of the library, one step a message",
         ctx do
      %{tree: media} = ctx
      person = person(ctx)
      document = AssistantPage.open_page!(ctx.page, person)

      applies(ctx, "A banner", [insert("<section><h2>Merry Christmas</h2></section>")])
      says(ctx, "The banner is at the top.")
      assert %{state: :done} = answered(ctx, document, "add banner for crismas", person)
      plain = now(document).tree

      calls(ctx, "media-find", %{"words" => "christmas"})

      applies(ctx, "A modern banner", [
        insert(
          ~s(<section class="relative isolate"><img src="media:#{media.id}" alt="Typed" srcset="/made-up.png 9w" class="absolute inset-0 size-full object-cover" /><h2 class="text-3xl md:text-5xl">Merry Christmas</h2><p>On social media: ask us</p></section>)
        )
      ])

      says(ctx, "The banner has a picture now.")
      answer = answered(ctx, document, "banner must have image and very modern", person)

      assert answer.state == :done
      refute answer.no_picture
      picture = document |> tags("img") |> Enum.find(&(Node.literal(&1, "alt") != "Old"))
      assert_library(picture, media)
      refute heex(document) =~ "media:#{media.id}"
      refute heex(document) =~ "made-up"

      assert [_second, _first] = now(document).past
      assert {:ok, undone} = EditorSession.undo(document.token)
      assert undone.tree == plain

      live = Ash.get!(Page, ctx.page.id, action: :master_get, authorize?: false)
      assert live.template == ctx.page.template
    end
  end

  test "the library answers what the words fit, and a picture that is there is changed whole",
       ctx do
    picture!(ctx.site, "mug.webp", "A red mug")
    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    [old] = tags(document, "img")

    calls(ctx, "media-find", %{"words" => "christmas trees"})

    applies(ctx, "The tree", [
      %{
        "kind" => "set_attr",
        "node_id" => old.id,
        "name" => "src",
        "value" => "media:#{ctx.tree.id}"
      }
    ])

    says(ctx, "The picture is the tree.")
    answer = answered(ctx, document, "Show our tree here.", ctx.editor)

    asked(ctx)
    found = JSON.encode!(asked(ctx)["messages"])
    assert found =~ "media:#{ctx.tree.id}"
    refute found =~ "A red mug"

    [picture] = tags(document, "img")
    assert_library(picture, ctx.tree)
    assert [sentence] = answer.changed
    assert unmarked(sentence) =~ ~s(Put the picture "A Christmas tree with lights" in)
  end

  test "who edits the page finds and places a picture here, as in its Assets sheet by hand",
       ctx do
    writer =
      create_user_with_permissions!([@page, "admin:dashboard:automation:decision"],
        site_id: ctx.site.id
      )

    document = AssistantPage.open_page!(ctx.page, writer)
    calls(ctx, "media-find", %{"words" => "christmas"})
    applies(ctx, "A picture", [insert(~s(<img src="media:#{ctx.tree.id}" />))])
    says(ctx, "The picture of the tree is at the top.")
    answer = answered(ctx, document, "Add a picture of our tree.", writer)

    body = asked(ctx)
    assert "media-find" in offered(body)
    refute JSON.encode!(body["messages"]) =~ "Find or place a picture"
    assert %{state: :done, tried: []} = answer
    assert [picture, _old] = tags(document, "img")
    assert_library(picture, ctx.tree)
  end

  for {who, permissions} <- [
        {"who only edits pages", [@page]},
        {"who keeps the library too", [@page, @media]}
      ] do
    @tag permissions: permissions
    test "a media.find that is never allowed is not there for somebody #{who}", ctx do
      {:ok, _rule} = MishkaAutomation.block_step("media.find", "No pictures.", opts(ctx))
      person = create_user_with_permissions!(ctx.permissions, site_id: ctx.site.id)
      document = AssistantPage.open_page!(ctx.page, person)
      before = heex(document)
      applies(ctx, "A picture", [insert(~s(<img src="media:#{ctx.tree.id}" />))])
      says(ctx, "The media library is not open to me here, so I placed no picture.")
      answer = answered(ctx, document, "Add a picture of our tree.", person)

      body = asked(ctx)
      refute "media-find" in offered(body)

      assert JSON.encode!(body["messages"]) =~
               "a rule of this site does not let an assistant do it"

      assert ["A picture", why] = answer.tried
      assert why =~ "not open to this person"
      assert heex(document) == before
    end
  end

  test "a rule of the site on the media library holds for the assistant, and the page still changes",
       ctx do
    {:ok, _rule} = MishkaAutomation.block_step("runtime:media:*", "No files.", opts(ctx))
    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    applies(ctx, "A line", [insert("<p>Open today</p>")])
    says(ctx, "The line is in. I may not use the media library here.")
    answer = answered(ctx, document, "Add a line and a picture.", ctx.editor)

    refute "media-find" in offered(asked(ctx))
    assert answer.state == :done
    assert heex(document) =~ "Open today"
  end

  test "no address but one of the library, of the page or of the person is placed", ctx do
    other = create_site!(host: "other-#{System.unique_integer([:positive])}.test")
    theirs = picture!(other, "theirs.webp", "Not ours")
    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    before = heex(document)

    for src <- [
          "https://pictures.example/tree.jpg",
          "media:#{theirs.id}",
          "media:#{@none}",
          "media:tree.webp"
        ] do
      applies(ctx, "A picture", [insert(~s(<img src="#{src}" alt="A tree" />))])
      says(ctx, "I could not place it.")
      answer = answered(ctx, document, "Add a picture.", ctx.editor)
      assert {src, answer.changed} == {src, []}
      assert ["A picture", "" <> _why] = answer.tried
      assert heex(document) == before
    end

    given = "https://pictures.example/given.jpg"
    applies(ctx, "A picture", [insert(~s(<img src="#{given}" alt="Ours" />))])
    says(ctx, "It is in.")

    assert %{changed: [_one]} =
             answered(ctx, document, "Put #{given} at the top.", ctx.editor)

    assert heex(document) =~ given
  end

  test "two that fit are shown small, and the one picked reaches the model by its name", ctx do
    second = picture!(ctx.site, "tree-2.webp", nil)
    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    calls(ctx, "media-find", %{"words" => "tree"})
    says(ctx, "Which one: media:#{ctx.tree.id} or media:#{second.id}?")
    answer = answered(ctx, document, "Add a picture of a tree.", ctx.editor)

    assert answer.state == :asks
    assert answer.text == "Which one: A Christmas tree with lights or tree 2?"
    assert Enum.map(answer.pictures, & &1["id"]) == [ctx.tree.id, second.id]
    assert Enum.all?(answer.pictures, &is_binary(&1["thumb"]))
    refute answer.no_picture

    asked(ctx)
    asked(ctx)
    says(ctx, "Fine.")

    answered(ctx, document, "Use this picture: tree 2", ctx.editor,
      about: %{"picture" => second.id}
    )

    told = JSON.encode!(asked(ctx)["messages"])
    assert told =~ "The picture they picked is media:#{second.id}"
    assert told =~ "Pictures shown to pick from"
  end

  test "an answer that looked and placed none says so", ctx do
    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    calls(ctx, "media-find", %{"words" => "submarine"})
    says(ctx, "No picture of the library fits.")
    answer = answered(ctx, document, "Add a picture of a submarine.", ctx.editor)

    assert answer.no_picture
    assert answer.pictures == []
    asked(ctx)
    assert JSON.encode!(asked(ctx)["messages"]) =~ "No picture has these words"
  end

  test "a picture that was found and not wanted is no reason to offer the library", ctx do
    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    calls(ctx, "media-find", %{"words" => "tree"})

    applies(ctx, "A line", [insert("<p>Winter sale</p>")])

    says(ctx, "The line is in.")
    answer = answered(ctx, document, "Add a line about the winter sale.", ctx.editor)
    assert answer.changed != []
    refute answer.no_picture
  end

  test "our card component for three things is placed three times by its call, never copied",
       ctx do
    create_component!(
      site_id: ctx.site.id,
      name: "shop-card",
      description: "A card for a product",
      template: ~s(<article class="shop-card-look"><h3>{@title}</h3></article>),
      attrs: [%{name: "title", type: "string", opts: %{required: true, doc: "Its heading"}}],
      slots: [],
      helpers: []
    )

    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    calls(ctx, "components-find", %{"words" => "card"})

    cards =
      for title <- ~w(Mugs Plates Bowls),
          into: "",
          do:
            ~s(<.component component_name="shop-card" site="#{ctx.site.name}" title="#{title}" />)

    applies(ctx, "Three cards", [insert(~s(<div class="grid md:grid-cols-3">#{cards}</div>))])
    says(ctx, "The three cards are in.")

    answer =
      answered(ctx, document, "Use our card component for mugs, plates, bowls.", ctx.editor)

    asked(ctx)
    found = ctx |> asked() |> Map.fetch!("messages") |> JSON.encode!()
    assert found =~ "shop-card"
    assert found =~ "Its heading"

    assert [_one] = answer.changed

    placed =
      for node <- Tree.walk(now(document).tree),
          Node.component_name(node) == "shop-card",
          do: Node.literal(node, "title")

    assert placed == ~w(Mugs Plates Bowls)
    refute heex(document) =~ "shop-card-look"
  end

  test "the skill speaks of the tools the assistant has, and of each of them" do
    %{files: [%{text: skill}]} = EditingPage.skill()
    tools = Assistant.tools("page")
    for tool <- tools, do: assert({tool, skill =~ tool} == {tool, true})

    named = ~r/\b[a-z_]+(?:\.find|:[a-z_]+:[a-z_]+)\b/ |> Regex.scan(skill) |> List.flatten()
    assert Enum.uniq(named) -- tools == []
  end

  test "the model is told the colours the site's theme names", ctx do
    Ash.create!(
      Stylesheet,
      %{name: "brand", kind: :theme, content: "@theme { --color-brandy: #a52a2a; }"},
      authorize?: false,
      tenant: ctx.site.id
    )

    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    says(ctx, "Brown.")
    answered(ctx, document, "Which colour is ours?", ctx.editor)
    assert JSON.encode!(asked(ctx)["messages"]) =~ "brandy"
  end
end
