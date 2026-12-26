# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.PostPublishedTest do
  @moduledoc """
  "When a post is published" (`MishkaAutomation.Hooks.PostEvents`): the picker and the model are
  offered the blog's one event for a post that goes live however it did, with the post's fields, and
  a person who publishes two posts starts two runs.
  """

  # The installer's discovery, the taps and the stand-in blog are every test's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Builder.StepSearch
  alias MishkaAutomation.Dev.SampleWorkflows
  alias MishkaAutomation.Test.BlogDesk
  alias MishkaAutomation.Triggers.{Events, Taps}
  alias MishkaInstaller.Event.Hook

  @published "blog:post:published"
  @before "blog:post:before_publish"
  @button "blog:blog_post:after_publish"

  test "is not offered where no blog fires it" do
    refute Events.known?(@published)
  end

  describe "with the blog" do
    setup do
      BlogDesk.install!()
      :ok
    end

    test "it is offered by its words and hands the post's fields" do
      assert {:ok, %{label: label, fields: fields}} = Events.fetch(@published)
      assert unmarked(label) == "A blog post is published (any way)"
      assert "post.title" in fields and "post.slug" in fields and "actor" in fields

      assert List.keyfind(Events.flat_options(nil), @published, 1)

      %{site: site, admin: admin} = automation_site(%{})
      found = StepSearch.search("post published", 1, %{site_id: site.id, actor: admin})
      assert JSON.encode!(found.starts) =~ "A blog post is published (any way)"
    end

    test "it stands first of a post's events, and the button's own says that it hears the button alone" do
      choices =
        Enum.find_value(Events.options(nil), fn {_group, choices} ->
          if List.keyfind(choices, @published, 1), do: choices
        end)

      assert [{first, @published} | others] = choices
      assert unmarked(first) =~ "(any way)"
      assert {button, @button} = List.keyfind(others, @button, 1)
      assert unmarked(button) =~ "(the button alone)"
    end

    test "the one asked before stands after them all, says that it asks nobody, and names this one" do
      choices =
        Enum.find_value(Events.options(nil), fn {_group, choices} ->
          if List.keyfind(choices, @before, 1), do: choices
        end)

      assert {words, @before} = List.last(choices)

      assert unmarked(words) ==
               "Before a blog post is published (any way). Answers at once, so it cannot ask a person · #{@before}"

      assert %{event: %{key: @published}, once: once} = Events.told_after(@before)
      assert once == "Start once a blog post is published instead"
    end

    test "the sample \"Share a published post\" starts one run however a post goes live" do
      sample = Enum.find(SampleWorkflows.all(%{}, 0), &(&1.name == "Share a published post"))
      ctx = live_workflow()

      workflow =
        published_workflow!(
          name: sample.name,
          project_id: ctx.project.id,
          draft: sample.draft,
          actor: ctx.admin,
          tenant: ctx.site.id
        )

      on_exit(fn ->
        Taps.put(ctx.site.id, %{})
        :sys.get_state(Taps)
      end)

      :sys.get_state(Taps)
      ref = watch_telemetry([Taps.heard_event()])
      site_id = ctx.site.id

      ways = [
        {"By its button", [@button], ctx.admin},
        {"Saved as published", [], ctx.admin},
        {"By its schedule", [], nil}
      ]

      for {title, before, actor} <- ways do
        post = BlogDesk.post!(site_id, %{title: title})
        for event <- before, do: Hook.call(event, post)
        Hook.call(@published, %{post: post, site_id: site_id, actor: actor})
        assert_receive {_heard, ^ref, %{queued: 1}, %{site_id: ^site_id, outcome: :queued}}
      end

      Oban.drain_queue(queue: :automation)

      titles =
        for run <- MishkaAutomation.list_runs!(actor: ctx.admin, tenant: site_id),
            run.workflow_id == workflow.id,
            do: run.input["post"]["title"]

      assert Enum.sort(titles) == ["By its button", "By its schedule", "Saved as published"]
    end

    test "a person who publishes two posts starts two runs, and one post told twice starts one" do
      ctx = live_workflow(%{"type" => "event", "settings" => %{"event" => @published}})

      on_exit(fn ->
        Taps.put(ctx.site.id, %{})
        :sys.get_state(Taps)
      end)

      :sys.get_state(Taps)
      ref = watch_telemetry([Taps.heard_event()])
      site_id = ctx.site.id
      first = BlogDesk.post!(site_id, %{title: "Blue mugs"})
      second = BlogDesk.post!(site_id, %{title: "Red mugs"})

      for post <- [first, second, first] do
        Hook.call(@published, %{post: post, site_id: site_id, actor: ctx.admin})
        assert_receive {_heard, ^ref, %{queued: 1}, %{site_id: ^site_id, outcome: :queued}}
      end

      Oban.drain_queue(queue: :automation)
      runs = MishkaAutomation.list_runs!(actor: ctx.admin, tenant: site_id)

      assert runs |> Enum.map(& &1.input["post"]["title"]) |> Enum.sort() == [
               "Blue mugs",
               "Red mugs"
             ]
    end
  end

  test "an event that names no record of its own never takes who did it for the record" do
    actor = %{id: "a-person", updated_at: nil}
    order = %{id: "an-order", updated_at: nil}

    assert Events.event_id("shop:order:paid", %{actor: actor, order: order}) ==
             "shop:order:paid:an-order:"

    assert Events.event_id("shop:order:paid", %{actor: actor}) == nil
  end
end
