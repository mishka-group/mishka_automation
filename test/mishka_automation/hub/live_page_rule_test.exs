# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.LivePageRuleTest do
  @moduledoc """
  What visitors see asks first, what they do not see yet runs alone, through the hub's door on a
  page of the site and a post of the blog: a new record counts with the value it gets when the call
  leaves an input out (`MishkaAutomation.Hub.Rules`, "A rule about some input").
  """
  # A plugin of a global event, and the built catalogue is the node's.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase

  alias MishkaAutomation.Hub.{Rule, Rules, Tool}
  alias MishkaAutomation.Test.{BlogDesk, DefaultsThing}
  alias MishkaAutomation.Tools
  alias MishkaCmsCore.Agent.Actions
  alias MishkaCmsCore.Runtime.Page

  require Ash.Query

  defmodule LiveRule do
    @moduledoc "The rules of a page's `create` and `update` as the core declares them from its next release on, for the core in `mix.lock`."
    use MishkaInstaller.Event.Hook, event: "agent:actions", initial: %{priority: 90}

    @impl true
    def call(%{actions: actions} = state),
      do: {:reply, %{state | actions: Enum.map(actions, &ruled/1)}}

    defp ruled(%{name: name} = map) when name in ["runtime:page:create", "runtime:page:update"],
      do: %{map | rule: :ask, rule_when: %{active: [true]}}

    defp ruled(map), do: map
  end

  @moduletag :capture_log
  @create "runtime:page:create"
  @update "runtime:page:update"

  setup do
    :ok = plug_in(Actions.event(), LiveRule)
    BlogDesk.install!()
    people = people!(["*"], apps: [:mishka_blog])

    Map.merge(people, %{
      live: create_page!(site_id: people.site.id, title: "Live", active: true),
      hidden: create_page!(site_id: people.site.id, title: "Hidden", active: false)
    })
  end

  defp call(user, ctx, tool, args),
    do: user |> caller(ctx.site.id, read_only: false) |> call_tool(tool, args)

  defp change(user, ctx, page, input),
    do: call(user, ctx, @update, %{"id" => page.id, "input" => input})

  defp page(path, more \\ %{}),
    do: %{
      "input" => Map.merge(%{"title" => "New", "path" => path, "template" => "<p>New</p>"}, more)
    }

  defp title(page), do: Ash.get!(Page, page.id, action: :master_get, authorize?: false).title

  defp at(path),
    do:
      Page
      |> Ash.Query.filter(path == ^path)
      |> Ash.read!(action: :master_read, authorize?: false)
      |> Map.fetch!(:results)

  test "a page visitors see asks first, one they do not see is changed alone, for a site's admin and a master",
       ctx do
    for {user, words} <- [{ctx.admin, "By the admin"}, {ctx.master, "By the master"}] do
      user |> change(ctx, ctx.hidden, %{"title" => words}) |> assert_allowed()
      assert title(ctx.hidden) == words

      assert {:asked, %{status: "waiting"}} = change(user, ctx, ctx.live, %{"title" => words})
      assert title(ctx.live) == "Live"
    end
  end

  test "making a page active asks, and so does taking an active one off the site", ctx do
    assert {:asked, _card} = change(ctx.admin, ctx, ctx.hidden, %{"active" => true})
    assert {:asked, _card} = change(ctx.admin, ctx, ctx.live, %{"active" => false})
  end

  test "a new page is active unless the call says otherwise, so it asks, and one that is not runs alone",
       ctx do
    for {user, path} <- [{ctx.admin, "/new-admin"}, {ctx.master, "/new-master"}] do
      assert {:asked, _card} = call(user, ctx, @create, page(path))
      assert {:asked, _card} = call(user, ctx, @create, page(path, %{"active" => true}))
      assert at(path) == []

      user |> call(ctx, @create, page(path, %{"active" => false})) |> assert_allowed()
      assert [%{active: false}] = at(path)
    end
  end

  test "a post made as published or scheduled asks, one made as a draft or with no status runs alone",
       ctx do
    post = fn slug, more ->
      %{"input" => Map.merge(%{"title" => slug, "slug" => slug, "content" => "<p>x</p>"}, more)}
    end

    for status <- ["published", "scheduled"],
        do:
          assert(
            {:asked, _card} =
              call(ctx.admin, ctx, "blog:blog_post:create", post.(status, %{"status" => status}))
          )

    assert BlogDesk.posts(ctx.site.id) == []

    for {slug, more} <- [{"draft", %{"status" => "draft"}}, {"left-out", %{}}],
        do: ctx.admin |> call(ctx, "blog:blog_post:create", post.(slug, more)) |> assert_allowed()

    assert ctx.site.id |> BlogDesk.posts() |> Enum.map(& &1.status) |> Enum.uniq() == [:draft]
  end

  test "an input left out counts as the action gives it, and one nobody knows before asks", ctx do
    cap = fn action, wanted, input ->
      tool = %Tool{
        name: "t:thing:x",
        resource: DefaultsThing,
        action: action,
        rule: :ask,
        rule_when: wanted
      }

      Rules.called(%Rule{tool: "*", cap: :alone}, tool, input, nil, [ctx.site.id]).cap
    end

    # A fixed default, of a new record only.
    assert cap.(:make, %{active: [true]}, %{}) == :ask
    assert cap.(:make, %{active: [true]}, %{"active" => nil}) == :ask
    assert cap.(:make, %{active: [true]}, %{"active" => false}) == :alone
    assert cap.(:change, %{active: [true]}, %{}) == :alone

    # What a change sets by itself.
    assert cap.(:change, %{touched: [true]}, %{}) == :ask
    assert cap.(:change, %{touched: [true]}, %{"touched" => false}) == :alone

    # A function, and what the action sets whatever the call says.
    assert cap.(:make, %{state: ["live"]}, %{}) == :ask
    assert cap.(:make, %{state: ["live"]}, %{"state" => "draft"}) == :alone
    assert cap.(:make, %{shown: [true]}, %{"shown" => false}) == :ask
    assert cap.(:make_shown, %{shown: [true]}, %{}) == :alone
  end

  test "the tool says which pages it asks for" do
    for name <- [@create, @update],
        do:
          assert(
            name |> Tools.of() |> Tools.AsksWhen.text() |> unmarked() ==
              "Asks first for one that is active"
          )
  end
end
