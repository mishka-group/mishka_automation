# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.AssistantPageEditTest do
  @moduledoc """
  The assistant in the page editor (#327), as a site admin and as a master: what a person asked for
  lands in the page they have open as one undo step, is told in words, and nothing goes live. Nobody's
  "agents on" switch is turned on by it, an agent outside still needs it, and what others change in the
  meantime stays.
  """
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.AI.Assistant
  alias MishkaAutomation.AssistantMessage
  alias MishkaAutomation.Test.{AI, AssistantPage}
  alias MishkaCmsBuilder.{AgentAccess, AgentDocument, EditorSession}
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Runtime.Authoring.Tree
  alias MishkaCmsCore.Runtime.Authoring.Tree.Serializer
  alias MishkaCmsCore.Runtime.Page

  @editor ["admin:dashboard:runtime:page"]

  setup :automation_site

  setup ctx do
    stand_in = AI.stand_in!()
    AI.provider!(stand_in, opts(ctx))
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    page = page!(ctx.site.id)

    %{
      stand_in: stand_in,
      page: page,
      editor: create_user_with_permissions!(@editor, site_id: ctx.site.id)
    }
  end

  defp page!(site_id) do
    {:ok, tree} =
      Tree.parse(
        ~s(<div id="root"><h1>Contact Us</h1><p>Say hello</p><a href="/old">Shop</a></div>)
      )

    {:ok, template} = Serializer.to_heex(tree)
    create_page!(site_id: site_id, template: template)
  end

  defp person(%{who: :master}), do: create_user_with_permissions!(["admin:dashboard:*"])
  defp person(ctx), do: ctx.editor

  defp reads(ctx, page),
    do:
      AI.expect_call(
        ctx.stand_in,
        {:tool_call, "builder-document-read",
         %{"input" => %{"source" => "page", "id" => page.id}}}
      )

  defp applies(ctx, page, label, ops),
    do:
      AI.expect_call(
        ctx.stand_in,
        {:tool_call, "builder-document-apply",
         %{"input" => %{"source" => "page", "id" => page.id, "label" => label, "ops" => ops}}}
      )

  defp says(ctx, text), do: AI.expect_call(ctx.stand_in, {:text, text})

  # The id of the element of `session` with the tag `tag`, and of the words in it.
  defp element(%{tree: tree}, tag) do
    node = Enum.find(Tree.walk(tree), &(&1.tag == tag))
    [words | _more] = Tree.children(tree, node.id)
    {node.id, words.id}
  end

  defp children(token, id), do: token |> now() |> Map.fetch!(:tree) |> Tree.children(id)

  # What the answer of the last call said of the places, as the model reads it.
  defp placed(%{body: body}) do
    results =
      for %{"content" => [_ | _] = content} <- body["messages"],
          %{"type" => "tool_result", "content" => told} <- content,
          do: told

    results |> List.last() |> told() |> JSON.decode!() |> Map.fetch!("placed")
  end

  defp told([%{"text" => text} | _more]), do: text
  defp told(text), do: text

  defp write(id, text), do: %{"kind" => "set_text", "node_id" => id, "text" => text}

  defp now(token) do
    {:ok, session} = EditorSession.fetch(token)
    session
  end

  defp heex(token), do: token |> now() |> Map.fetch!(:tree) |> Serializer.serialize()

  defp answered(document, text, person, opts \\ []) do
    assert {:ok, %{run_id: run_id}} = Assistant.ask(document, text, person, opts)
    drain()
    AssistantMessage.of_run(run_id, opts[:site_id] || site_of(document))
  end

  defp site_of(%{token: token}), do: now(token).site_id

  for who <- [:site_admin, :master] do
    @tag who: who
    test "a #{who}: what they asked for is in their editor, one undo step, and not live", ctx do
      %{page: page} = ctx
      person = person(ctx)
      document = AssistantPage.open_page!(page, person)
      before = now(document.token)
      {heading, words} = element(before, "h1")

      reads(ctx, page)
      applies(ctx, page, "A new heading", [write(words, "Talk to us")])

      applies(ctx, page, "A line added", [
        %{
          "kind" => "insert",
          "parent_id" => nil,
          "index" => 9,
          "template" => "<p>Open 9 to 5</p>"
        }
      ])

      says(ctx, "The heading and a line under it are new.")
      answer = answered(document, "Make it warmer.", person)

      assert answer.state == :done
      assert answer.document_kind == "page"
      assert [words, line] = Enum.map(answer.changed, &unmarked/1)
      assert words == ~s(Changed the words "Contact Us" to "Talk to us".)
      assert line =~ ~s("Open 9 to 5")
      assert %{"element" => ^heading} = hd(answer.parts)
      assert heex(document.token) =~ "Talk to us"
      assert [%{author_type: :ai}] = now(document.token).past

      live = Ash.get!(Page, page.id, action: :master_get, authorize?: false)
      assert live.template == page.template
      refute AgentAccess.on(:page, page.id, page.site_id)

      assert {:ok, undone} = EditorSession.undo(document.token)
      assert undone.tree == before.tree
    end
  end

  test "an edit the builder refuses is told, with why, and nothing is changed", ctx do
    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    applies(ctx, ctx.page, "A new heading", [write("n00000000", "Talk to us")])
    says(ctx, "I could not find the heading.")
    answer = answered(document, "Make it warmer.", ctx.editor)

    assert answer.changed == []
    assert ["A new heading", why] = answer.tried
    assert is_binary(why) and why != ""
    assert now(document.token).past == []
  end

  test "long words that end differently are told from where they differ", ctx do
    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    {_paragraph, words} = document.token |> now() |> element("p")
    long = "This page says who we are, what we make in our small shop and why you may like it."
    applies(ctx, ctx.page, "Longer", [write(words, long)])
    applies(ctx, ctx.page, "The answer time", [write(words, long <> " We answer in a day.")])
    says(ctx, "It says when you answer.")

    assert [_longer, added] = answered(document, "Say when we answer.", ctx.editor).changed

    assert unmarked(added) ==
             ~s(Changed the words "…may like it." to "…may like it. We answer in a day.".)
  end

  test "the model is told where a new and a moved element stand, and the person reads the same",
       ctx do
    %{page: page} = ctx
    document = AssistantPage.open_page!(page, ctx.editor)
    {root, _words} = document.token |> now() |> element("div")
    {link, _words} = document.token |> now() |> element("a")
    line = %{"kind" => "insert", "parent_id" => root, "template" => "<p>Free delivery</p>"}

    applies(ctx, page, "A line", [Map.put(line, "index", 1)])

    applies(ctx, page, "The link first", [
      %{"kind" => "move", "node_id" => link, "parent_id" => root, "index" => 0}
    ])

    says(ctx, "The line is in.")
    answer = answered(document, "Add a line under the heading.", ctx.editor)

    # Beside what it stands now, by the page's own tree.
    order =
      for %{kind: :tag, tag: tag} = node <- children(document.token, root), do: {tag, node.id}

    assert [{"a", ^link} | _rest] = order

    _asked = AI.assert_asked(ctx.stand_in)
    [placed] = ctx.stand_in |> AI.assert_asked() |> placed()
    assert placed["element"] == ~s(the paragraph "Free delivery")
    assert placed["in"] =~ "the section"

    # The builder of the day decides what 1 counts, so either neighbour is right when it is told.
    assert {placed["after"], placed["before"]} in [
             {nil, ~s(the heading "Contact Us")},
             {~s(the heading "Contact Us"), ~s(the paragraph "Say hello")}
           ]

    [moved] = ctx.stand_in |> AI.assert_asked() |> placed()
    assert %{"node_id" => ^link, "after" => nil, "before" => "" <> _first} = moved

    assert [added, moved] = Enum.map(answer.changed, &unmarked/1)

    assert added =~
             ~r/^Added the paragraph "Free delivery" (after|before) the heading "Contact Us"\.$/

    assert moved =~ ~s(Moved the link "Shop": it is before )
  end

  test "what others change in the meantime stays", ctx do
    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    {_heading, words} = element(now(document.token), "h1")
    {_paragraph, line} = element(now(document.token), "p")
    applies(ctx, ctx.page, "A new heading", [write(words, "Talk to us")])
    says(ctx, "The heading is new.")
    assert {:ok, %{run_id: run_id}} = Assistant.ask(document, "Make it warmer.", ctx.editor)

    {:ok, _typed} =
      EditorSession.apply_ops(document.token, [write(line, "Typed by a person")], "Typed")

    drain()
    assert %{changed: [_one]} = AssistantMessage.of_run(run_id, ctx.site.id)
    assert heex(document.token) =~ "Typed by a person"
    assert heex(document.token) =~ "Talk to us"
    assert length(now(document.token).past) == 2
  end

  test "the person's words and what they chose reach the model, and no other tool does", ctx do
    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    {link, _words} = element(now(document.token), "a")
    says(ctx, "It leads to the shop.")

    answered(document, "Where does this go?", ctx.editor,
      about: %{"step" => link, "name" => ~s(the link "Shop")}
    )

    body = AI.assert_asked(ctx.stand_in).body
    told = JSON.encode!(body)
    assert told =~ "Where does this go?"
    assert told =~ link

    assert Assistant.tools("page") ==
             ~w(builder:document:read builder:document:apply media.find components.find page.details pages.find components.add)

    refute told =~ "workflows-apply"
  end

  test "a person who may not open the page editor, and one of another site, ask nothing", ctx do
    document = AssistantPage.open_page!(ctx.page, ctx.editor)

    without =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

    assert {:error, sentence} = Assistant.ask(document, "Make it warmer.", without)
    assert sentence =~ "not something you may change here"

    other = create_site!(host: "other-#{System.unique_integer([:positive])}.test")
    stranger = create_user_with_permissions!(@editor, site_id: other.id)
    assert {:error, _sentence} = Assistant.ask(document, "Make it warmer.", stranger)
    refute_received {:ai_stand_in, _port, _seen}
  end

  test "while it works an agent outside is still told to have the switch turned on", ctx do
    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    says(ctx, "Nothing to do.")
    assert {:ok, _working} = Assistant.ask(document, "Is it fine?", ctx.editor)

    assert {:error, _refused} =
             AgentDocument
             |> Ash.ActionInput.for_action(
               :read_document,
               %{source: "page", id: ctx.page.id},
               actor: ctx.editor,
               tenant: ctx.site.id
             )
             |> Ash.run_action()

    drain()
    refute AgentAccess.on(:page, ctx.page.id, ctx.site.id)
  end
end
