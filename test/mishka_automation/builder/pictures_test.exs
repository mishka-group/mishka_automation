# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.PicturesTest do
  @moduledoc """
  A picture of the library in the edits of an agent (`Pictures.fill/2`): all of it written out, in an
  image, a component and a style, and only what is one. Who is offered it is in
  `MishkaAutomation.Hub.PagePartsTest`.
  """
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.Builder.Pictures
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Runtime.Authoring.Tree
  alias MishkaCmsCore.Runtime.Authoring.Tree.Node
  alias MishkaCmsCore.Runtime.Media.Derivatives

  doctest Pictures

  setup :automation_site

  setup ctx do
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")

    media =
      create_media!(
        site_id: ctx.site.id,
        name: "mug",
        type: :images,
        description: "A red mug",
        dimensions: %{"width" => 1600, "height" => 900},
        relative_path:
          "/uploads/#{ctx.site.id}/media/mug #{System.unique_integer([:positive])}.webp"
      )

    editor =
      create_user_with_permissions!(
        ["admin:dashboard:runtime:page", "admin:dashboard:runtime:media"],
        site_id: ctx.site.id
      )

    %{media: media, for: %{actor: editor, site_id: ctx.site.id}}
  end

  defp insert(heex), do: %{"kind" => "insert", "index" => 0, "template" => heex}

  defp first(%{"template" => heex}, name) do
    {:ok, tree} = Tree.parse(heex)
    Enum.find(Tree.walk(tree), &(&1.tag == name or Node.component_name(&1) == name))
  end

  test "on an image it is all the library says of it, and nothing the agent typed of that", ctx do
    op =
      insert(
        ~s(<img class="w-full" src="media:#{ctx.media.id}" srcset="/typed.png 2x" width="1" />)
      )

    assert {:ok, %{sent: [sent], said: [sent]}} = Pictures.fill([op], ctx.for)
    image = first(sent, "img")

    for {name, value} <- Derivatives.attributes(ctx.media),
        do: assert({name, Node.literal(image, name)} == {name, to_string(value)})

    assert Node.literal(image, "alt") == "A red mug"
    assert Node.literal(image, "class") == "w-full"
    refute sent["template"] =~ "typed"
    assert Pictures.unknown([op], "", fn -> "" end) == nil
  end

  test "on a component it is the address and what that component declares", ctx do
    create_component!(
      site_id: ctx.site.id,
      name: "photo",
      template: ~s(<img src={@src} alt={@alt} />),
      attrs: [%{name: "src", type: "string"}, %{name: "alt", type: "string"}],
      slots: [],
      helpers: []
    )

    call = ~s(<.component component_name="photo" site="Global" src="media:#{ctx.media.id}" />)
    assert {:ok, %{sent: [sent]}} = Pictures.fill([insert(call)], ctx.for)
    photo = first(sent, "photo")

    assert Node.literal(photo, "src") == Derivatives.attributes(ctx.media)["src"]
    assert Node.literal(photo, "alt") == "A red mug"
    assert Node.literal(photo, "srcset") == nil
  end

  test "in a style it is the address alone, with nothing that ends it early",
       ctx do
    style = ~s|<div style="background-image: url('media:#{ctx.media.id}')"></div>|
    assert {:ok, %{sent: [sent]}} = Pictures.fill([insert(style)], ctx.for)
    assert sent["template"] =~ String.replace(ctx.media.relative_path, " ", "%20")
    refute sent["template"] =~ "media:"
  end

  test "on an image that is there the rest of it changes too, after the agent's own edits", ctx do
    heex = ~s(<img data-node-id="n1a2b3c4d" src="/old.png" alt="Old" width="1600" />)
    ctx_of = Map.put(ctx.for, :document, fn -> {:ok, %{heex: heex}} end)

    ops = [
      %{
        "kind" => "set_attr",
        "node_id" => "n1a2b3c4d",
        "name" => "src",
        "value" => "media:#{ctx.media.id}"
      },
      %{"kind" => "set_attr", "node_id" => "n1a2b3c4d", "name" => "alt", "value" => "Typed"},
      %{"kind" => "set_text", "node_id" => "n9a8b7c6d", "text" => "Hello"}
    ]

    assert {:ok, %{sent: sent, said: said}} = Pictures.fill(ops, ctx_of)
    assert [%{"name" => "src", "picture" => "A red mug"}, %{"kind" => "set_text"}] = said
    assert [%{"name" => "src", "value" => "/" <> _}, %{"kind" => "set_text"} | beside] = sent
    refute Enum.any?(sent, &is_map_key(&1, "picture"))

    written = Map.new(beside, &{&1["name"], &1["value"]})
    assert written["alt"] == "A red mug"
    assert written["height"] == "900"
    # It is 1600 wide already, and an edit that changes nothing refuses the whole list.
    refute is_map_key(written, "width")
  end

  test "words about social media are no picture, and no right is asked for them", ctx do
    ops = [insert("<p>On social media: ask us (media: open)</p>")]
    nobody = create_user_with_permissions!(["admin:dashboard:runtime:page"], site_id: ctx.site.id)
    assert {:ok, %{sent: ^ops}} = Pictures.fill(ops, %{ctx.for | actor: nobody})
  end

  test "a file's name, and the id of another file, place nothing", ctx do
    document =
      create_media!(
        site_id: ctx.site.id,
        name: "prices",
        type: :documents,
        relative_path: "/uploads/#{ctx.site.id}/media/#{System.unique_integer([:positive])}.pdf"
      )

    assert {:error, why} = Pictures.fill([insert(~s(<img src="media:mug.webp" />))], ctx.for)
    assert unmarked(why) =~ "never by its file's name"

    assert {:error, why} =
             Pictures.fill([insert(~s(<img src="media:#{document.id}" />))], ctx.for)

    assert unmarked(why) =~ "is no picture of this site"
  end

  test "an address nobody gave is found wherever a picture can be" do
    made_up = "https://pictures.example/mug.jpg"

    for op <- [
          insert(~s(<img src="#{made_up}" />)),
          insert(~s(<video poster="#{made_up}"></video>)),
          insert(~s(<source srcset="#{made_up} 2x" />)),
          insert(~s|<div style="background: url(#{made_up})"></div>|),
          insert(~s|<div class="bg-[url('#{made_up}')]"></div>|),
          insert(~s(<.component component_name="card" site="Global" image="#{made_up}" />)),
          %{"kind" => "set_attr", "node_id" => "n1a2b3c4d", "name" => "src", "value" => made_up}
        ] do
      assert {op, Pictures.unknown([op], "", fn -> "" end)} == {op, made_up}
      assert Pictures.unknown([op], ~s(<img src="#{made_up}" />), fn -> flunk("asked") end) == nil
      assert Pictures.unknown([op], "", fn -> "Use #{made_up}, please" end) == nil
    end

    link = insert(~s(<a href="https://pictures.example/mug.jpg">The mug</a>))
    assert Pictures.unknown([link], "", fn -> "" end) == nil
  end
end
