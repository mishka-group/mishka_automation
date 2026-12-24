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
  alias MishkaAutomation.Test.BlogDesk
  alias MishkaAutomation.Triggers.{Events, Taps}
  alias MishkaInstaller.Event.Hook

  @published "blog:post:published"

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
