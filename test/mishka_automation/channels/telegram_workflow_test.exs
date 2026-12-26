# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.TelegramWorkflowTest do
  @moduledoc """
  A site with its bot on Telegram (#17, #47), played by the practice chat: a published post is asked
  about and then posted in the group, a group starts a workflow, and a site that switched Telegram
  off hears and sends nothing and is told what its workflows miss.
  """

  # serve_localhost!/1 caches the master site for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Chat
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Channels.{PostStep, Rooms, Telegram}
  alias MishkaAutomation.Channels.Practice.World
  alias MishkaAutomation.Channels.Telegram.SendStep
  alias MishkaAutomation.{Run, Scope, StepType, Wait}
  alias MishkaAutomation.Settings.Installed
  alias MishkaAutomation.Test.BlogDesk

  setup :serve_localhost!
  setup :automation_site

  setup ctx do
    chat = connect_chat!(ctx, plays: "telegram")
    say(chat, "/ask are you there", in: group())
    drain()
    %{chat: chat, group: Enum.find(rooms(chat), &(&1.kind == :group))}
  end

  defp said(ctx), do: ctx.chat |> lines(in: group()) |> List.last()

  defp approve(ctx) do
    [card] = Ash.read!(Wait, tenant: ctx.site.id, authorize?: false, page: false)
    {:ok, _answered} = MishkaAutomation.answer_wait(card, %{"answer" => "approved"}, opts(ctx))
    drain()
    card
  end

  defp runs(ctx),
    do: Ash.read!(Run, tenant: ctx.site.id, authorize?: false, page: false)

  defp draft(settings, trigger \\ %{"type" => "manual"}) do
    %{
      "meta" => %{"name" => "Tell the group"},
      "triggers" => [trigger],
      "groups" => [%{"key" => "one", "name" => "One"}],
      "steps" => [
        %{
          "id" => "tell",
          "group" => "one",
          "type" => "telegram.send_message",
          "name" => "Tell the group",
          "settings" => settings
        }
      ]
    }
  end

  defp button_draft(ctx),
    do:
      draft(%{
        "room" => Rooms.key(ctx.group),
        "text" => "**{{input.title}}** is live",
        "button" => "Read it",
        "button_url" => "https://shop.test/{{input.slug}}"
      })

  test "it connects in its steps, and its rooms have Telegram's own ids", ctx do
    assert %{account: %{state: :connected, name: "@shop_helper_" <> _, external_id: id}} =
             read(ctx.chat)

    assert String.starts_with?(ctx.chat.token, id <> ":AA")
    assert ctx.group.external_id == "-7"

    assert {:ok, %{last: %{"said" => "/ask are you there"}}} = World.bot(ctx.chat.token)
    assert World.again(ctx.chat.token, sign: :wrong) == 401
  end

  test "with the privacy mode on, Telegram does not send what a group says to nobody", ctx do
    before = length(events(ctx.chat))
    assert say(ctx.chat, "Lunch?", in: group()) == :kept
    World.privacy(ctx.chat.token, false)
    assert say(ctx.chat, "Lunch?", in: group()) == 200
    assert length(events(ctx.chat)) == before
  end

  test "a published post is asked about, and then it is in the group", ctx do
    BlogDesk.install!()

    {:ok, workflow} =
      MishkaAutomation.create_from_template(
        "share_post",
        %{
          answers: %{
            "channel" => Rooms.key(ctx.group),
            "posts_at" => "https://shop.test/blog",
            "message" => "**{{input.post.title}}**",
            "approver" => "user:" <> ctx.admin.id
          },
          project_id: ctx.project.id
        },
        opts(ctx)
      )

    {:ok, published} = MishkaAutomation.publish_workflow(workflow, %{}, opts(ctx))
    post = %{"title" => "Blue <mugs>", "slug" => "blue-mugs"}

    start_run!(
      %{workflow_id: at_level!(published, 4).id, input: %{"post" => post}},
      opts(ctx)
    )

    drain()
    assert {"Lena Fischer", "/ask are you there"} = said(ctx)
    approve(ctx)

    assert {_bot, "Blue <mugs>\nBlue <mugs>\n\nhttps://shop.test/blog/blue-mugs"} = said(ctx)
    assert [%{state: :succeeded}] = runs(ctx)
  end

  test "one approval posts it in the group and in another chat, and one that refuses stops no other",
       ctx do
    BlogDesk.install!()
    other = connect_chat!(ctx, name: "News bot")
    [theirs] = rooms(other)
    answer_with(ctx.chat, :gone)

    {:ok, workflow} =
      MishkaAutomation.create_from_template(
        "share_post",
        %{
          answers: %{
            "channel" => Rooms.key(ctx.group),
            "second" => Rooms.key(theirs),
            "third" => Rooms.key(theirs),
            "posts_at" => "https://shop.test/blog",
            "approver" => "user:" <> ctx.admin.id
          },
          project_id: ctx.project.id
        },
        opts(ctx)
      )

    # The same room named twice gets the post once.
    assert ["approve", "send", "send_2"] = Enum.map(workflow.draft["steps"], & &1["id"])
    {:ok, published} = MishkaAutomation.publish_workflow(workflow, %{}, opts(ctx))
    post = %{"title" => "Blue mugs", "slug" => "blue-mugs"}

    start_run!(
      %{workflow_id: at_level!(published, 4).id, input: %{"post" => post}},
      opts(ctx)
    )

    drain()
    approve(ctx)
    assert {_bot, said} = other |> lines() |> List.last()
    assert said =~ "https://shop.test/blog/blue-mugs"
    assert [%{state: :failed}] = deliveries(ctx.chat)
    assert {"Lena Fischer", "/ask are you there"} = said(ctx)
  end

  test "its own step writes with a button, once, and only in a room on Telegram", ctx do
    workflow =
      %{project_id: ctx.project.id, draft: button_draft(ctx)}
      |> published_workflow!(opts(ctx))
      |> at_level!(4)

    start_run!(
      %{workflow_id: workflow.id, input: %{"title" => "The mug", "slug" => "mug"}},
      opts(ctx)
    )

    drain()
    assert [%{state: :succeeded}] = runs(ctx)
    assert {_bot, "The mug is live"} = said(ctx)
    {:ok, bot} = World.bot(ctx.chat.token)

    assert [%{"label" => "Read it", "url" => "https://shop.test/mug"}] =
             List.last(bot.rooms["g7"].lines).buttons

    other = connect_chat!(ctx)
    [theirs] = rooms(other)
    context = %{site_id: ctx.site.id, actor: ctx.admin}
    {:ok, settings} = PostStep.Settings.builder(%{room: Rooms.key(theirs), text: "Hi"})
    assert [_missing] = SendStep.sandbox_warnings(settings, context)
    [room | _rest] = SendStep.setup_keys(context)

    assert Enum.map(room[:options], &elem(&1, 1)) ==
             ctx.chat
             |> rooms()
             |> Enum.map(&Rooms.key/1)
             |> Enum.sort_by(&(&1 == Rooms.key(ctx.group)))
  end

  test "a button needs its page, and a page its button" do
    for {field, attrs} <- [button_url: %{button: "Open"}, button: %{button_url: "https://a.test"}] do
      assert {:error, errors} =
               %{room: "room.x", text: "Hi"} |> Map.merge(attrs) |> PostStep.Settings.builder()

      assert inspect(errors) =~ to_string(field)
    end
  end

  test "switched off for the site, its step is missing there, and nothing is heard or sent",
       ctx do
    workflow =
      published_workflow!(%{project_id: ctx.project.id, draft: button_draft(ctx)}, opts(ctx))

    assert %{used: 1, title: "Telegram"} = Installed.fetch(Telegram.plugin(), ctx.site.id)
    assert {:error, :reason} = Installed.set(ctx.admin, ctx.site.id, Telegram.plugin(), false)

    {:ok, _off} = Installed.set(ctx.admin, ctx.site.id, Telegram.plugin(), false, "Not now")
    assert "telegram.send_message" in StepType.off_keys(ctx.site.id)
    refute SendStep in StepType.usable(ctx.site.id)
    refute "telegram.send_message" in StepType.off_keys(create_site!().id)

    {:ok, changed} =
      Scope.update(
        workflow,
        :save_draft,
        %{draft: put_in(button_draft(ctx), ["meta", "name"], "Again")},
        ctx.admin
      )

    assert {:error, error} = MishkaAutomation.publish_workflow(changed, %{}, opts(ctx))
    assert Exception.message(error) =~ "turned off on this site"

    assert say(ctx.chat, "/ask", in: group()) == 429

    {:ok, _id} =
      MishkaAutomation.Channels.deliver(ctx.site.id, ctx.group.id, %{text: "Hi"}, "one")

    drain()

    assert %{state: :queued, note: "Its plugin is off here."} =
             ctx.chat |> deliveries() |> List.last()

    assert {"Lena Fischer", _asked} = said(ctx)
  end
end
