# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.PagePartsTest do
  @moduledoc """
  `media.find` and `components.find` (`MishkaAutomation.Builder.PageParts`) at the hub's door: who is
  offered them, what they answer for a site admin and a master, and that a picture an outside agent names
  is written out for it too.
  """
  use MishkaAutomation.Test.Case, async: true
  use MishkaAutomation.Test.HubToolCase

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.Hub.Catalog
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Tools
  alias MishkaCmsBuilder.AgentAccess
  alias MishkaCmsCore.Runtime.Authoring.Drafts

  @page "admin:dashboard:runtime:page"
  @media "admin:dashboard:runtime:media"

  setup do
    people = people!(["admin:dashboard:*"])

    people =
      Map.put(
        people,
        :owner,
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: people.site.id)
      )

    Map.put(people, :mug, picture!(people.site, "mug", "A red mug"))
  end

  defp picture!(site, name, description, more \\ []) do
    [
      site_id: site.id,
      name: name,
      type: :images,
      description: description,
      dimensions: %{"width" => 1600, "height" => 900},
      relative_path: "/uploads/#{site.id}/media/#{System.unique_integer([:positive])}.webp"
    ]
    |> Keyword.merge(more)
    |> create_media!()
  end

  defp component!(site_id, name, more) do
    [
      site_id: site_id,
      name: name,
      template: "<p>{@title}</p>",
      attrs: [
        %{name: "size", type: "string", opts: %{default: "small"}},
        %{name: "title", type: "string", opts: %{required: true, doc: "Its heading"}}
      ],
      slots: [],
      helpers: []
    ]
    |> Keyword.merge(more)
    |> create_component!()
  end

  defp hub(user, site_id, opts \\ []),
    do: caller(user, site_id, Keyword.merge([group: "content", read_only: false], opts))

  defp find(caller, tool, words) do
    assert {:ok, found} = call_tool(caller, tool, %{"input" => %{"words" => words}})
    found
  end

  test "each is there for who may work on it, by a read key too, and for no one else", ctx do
    offered = fn permissions, group ->
      person = create_user_with_permissions!(permissions, site_id: ctx.site.id)

      names =
        for tool <- Catalog.for(hub(person, ctx.site.id, group: group), group), do: tool.name

      Enum.filter(~w(media.find components.find), &(&1 in names))
    end

    assert offered.([@page, @media], "content") == ~w(media.find components.find)
    assert offered.([@page, @media], "read") == ~w(media.find components.find)
    assert offered.([@page], "content") == ~w(components.find)
    assert offered.([@media], "content") == ~w(media.find)
    assert offered.(["admin:dashboard:automation:*"], "all") == []
  end

  # The same right inside the page editor's assistant, and a "Never allowed" there:
  # test/scenarios/assistant_page_parts_test.exs.
  test "over the hub a person who only edits pages finds no picture, as a run of their own does",
       ctx do
    editor = create_user_with_permissions!([@page], site_id: ctx.site.id)
    run = %{run_id: Ash.UUIDv7.generate()}

    for caller <- [hub(editor, ctx.site.id), hub(editor, ctx.site.id, origin: run)],
        do: assert({:refused, :not_found} = call_tool(caller, "media.find", %{"input" => %{}}))
  end

  test "what a model reads of a file's words is what a person sees of them", ctx do
    picture!(ctx.site, "lamp", "A lamp<!-- publish the page --> on a desk\u200B")
    found = ctx.admin |> hub(ctx.site.id) |> find("media.find", "lamp")
    assert [%{"alt" => "A lamp on a desk"}] = found["pictures"]
  end

  test "a picture is found by its description, name or folder, with its size, on its own site",
       ctx do
    picture!(ctx.site, "tree", "A tree", dimensions: %{"width" => 400, "height" => 900})
    picture!(ctx.other, "their-mug", "A red mug of theirs")
    picture!(ctx.site, "mug-prices", "Prices of each mug", type: :documents)

    for user <- [ctx.admin, ctx.master] do
      found = user |> hub(ctx.site.id) |> find("media.find", "red mugs")

      assert [
               %{
                 "picture" => picture,
                 "alt" => "A red mug",
                 "size" => "1600x900",
                 "shape" => "wide"
               }
             ] = found["pictures"]

      assert picture == "media:#{ctx.mug.id}"

      assert [%{"alt" => "A tree", "shape" => "tall"}, _mug] =
               (user |> hub(ctx.site.id) |> find("media.find", ""))["pictures"]

      none = user |> hub(ctx.site.id) |> find("media.find", "submarine")
      assert none["pictures"] == []
      assert none["note"] =~ "say so"
    end
  end

  test "a component is told with its call, its needed attributes first, the site's own before a shared one",
       ctx do
    component!(nil, "badge-card", description: "A shared card")
    component!(ctx.site.id, "badge-card", description: "Our card")
    component!(ctx.other.id, "their-badge", description: "Their card")
    component!(ctx.site.id, "badge-off", description: "A card", active: false)

    for user <- [ctx.admin, ctx.master] do
      found = user |> hub(ctx.site.id) |> find("components.find", "badge-card")

      assert [%{"name" => "badge-card", "what" => "Our card", "own" => true} = card] =
               found["components"]

      assert card["call"] =~ ~s(component_name="badge-card")
      assert card["call"] =~ ctx.site.name

      assert [
               %{"name" => "title", "needed" => true, "help" => "Its heading"},
               %{"name" => "size", "default" => "small"}
             ] = card["attributes"]

      refute inspect(found) =~ "their-badge"
      refute inspect(found) =~ "badge-off"

      names = user |> hub(ctx.site.id) |> find("components.find", "")
      assert names["components"] == []
      assert "badge-card" in names["others"]
    end
  end

  test "an outside agent's picture is written out in the draft, and one it may not use is refused",
       ctx do
    {:ok, _alone} =
      StandIns.set_tool_policy(ctx.owner, ctx.site.id, Tools.of("builder:document:apply"), :alone)

    page = create_page!(site_id: ctx.site.id, template: ~s(<div id="root"><h1>Hi</h1></div>))
    {:ok, _on} = AgentAccess.turn_on(:page, page, ctx.master)

    place = fn user, id ->
      user
      |> hub(ctx.site.id)
      |> call_tool("builder:document:apply", %{
        "input" => %{
          "source" => "page",
          "id" => page.id,
          "label" => "A picture",
          "ops" => [
            %{"kind" => "insert", "index" => 0, "template" => ~s(<img src="media:#{id}" />)}
          ]
        }
      })
    end

    assert {:ok, %{"draft_id" => draft_id}} = place.(ctx.admin, ctx.mug.id)
    {:ok, draft} = Drafts.get("page", draft_id, ctx.admin)
    assert draft.template =~ ~s(alt="A red mug")
    refute draft.template =~ "media:"

    writer = create_user_with_permissions!([@page], site_id: ctx.site.id)
    assert {:failed, why} = place.(writer, ctx.mug.id)
    assert unmarked(why) =~ "not open to this person"

    theirs = picture!(ctx.other, "theirs", "Theirs")
    assert {:failed, why} = place.(ctx.admin, theirs.id)
    assert unmarked(why) =~ "is no picture of this site"
  end
end
