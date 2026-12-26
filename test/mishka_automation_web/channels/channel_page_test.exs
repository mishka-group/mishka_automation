# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Channels.ChannelPageTest do
  @moduledoc """
  The page of one chat platform (#60) once an account is connected: its numbers, its rooms and the
  form of one, the messages as they pass, and what was not delivered.
  """

  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.Chat

  alias MishkaAutomation.{ChannelRoom, Channels, Scope}
  alias MishkaAutomation.Channels.Practice.World
  alias MishkaAutomation.Channels.{Rooms, Rules}
  alias MishkaAutomationWeb.Routes

  @channel Routes.channel_path("practice")
  @write "admin:dashboard:automation:channels:write"
  @read "admin:dashboard:automation:channels"

  setup ctx do
    writer = create_user_with_permissions!([@write], site_id: ctx.site.id)
    chat = connect_chat!(ctx, by: writer)
    [room] = rooms(chat)
    %{writer: writer, chat: chat, room: room}
  end

  defp open(ctx, user \\ nil) do
    {:ok, view, _html} =
      build_conn_for_host() |> log_in(user || ctx.writer) |> live(@channel)

    settled(view)
    view
  end

  # The page has heard what changed, then asked itself to read, then read.
  defp settled(view) do
    render(view)
    render(view)
    render_async(view)
  end

  defp press(view, testid), do: view |> element("[data-testid=#{testid}]") |> render_click()
  defp line(text), do: ~s([data-testid=channel-log-line]) <> text

  defp send!(ctx, text) do
    {:ok, id} = Channels.deliver(ctx.site.id, ctx.room.id, %{text: text}, text)
    drain()
    id
  end

  test "what is heard and sent passes on the page with how it ended, and never its words", ctx do
    view = open(ctx)
    assert has_element?(view, "[data-testid=channel-number-rooms]", "1")

    say(ctx.chat, "my secret order")
    drain()
    send!(ctx, "our secret answer")
    settled(view)

    assert has_element?(view, line("[data-tone=mute]"), "wrote to the bot")
    assert has_element?(view, line("[data-tone=ok]"), "out")
    refute render(view) =~ "secret"

    view |> element(line("[data-tone=ok]")) |> render_click()
    assert has_element?(view, "[data-testid=channel-line]", "The chat took all of it.")
    refute has_element?(view, "[data-testid=channel-line-again]")
    refute render(view) =~ "secret"
  end

  test "a request with a wrong proof is a red line, and the view Refused holds only that", ctx do
    view = open(ctx)
    say(ctx.chat, "Hi")
    World.again(ctx.chat.token, sign: :wrong)
    drain()
    press(view, "channel-log-view-refused")
    settled(view)

    assert has_element?(view, line("[data-tone=bad]"), "not the platform's")
    refute has_element?(view, line("[data-tone=mute]"))

    press(view, "channel-log-view-waits")
    settled(view)
    assert has_element?(view, "[data-testid=channel-log-none]")
  end

  test "what was not delivered is said with why, and is sent again from the page", ctx do
    answer_with(ctx.chat, :gone)
    send!(ctx, "First")
    answer_with(ctx.chat, :ok)
    view = open(ctx)
    assert has_element?(view, "[data-testid=channel-failed]", "1 message could not be sent")

    press(view, "channel-failed-again")
    drain()
    settled(view)
    refute has_element?(view, "[data-testid=channel-failed]")
    assert {"Shop helper", "First"} = ctx.chat |> lines() |> List.last()
  end

  test "a message with no answer is sent again only from its own line", ctx do
    answer_with(ctx.chat, :silent)
    send!(ctx, "First")
    answer_with(ctx.chat, :ok)
    view = open(ctx)
    refute has_element?(view, "[data-testid=channel-failed]")
    assert has_element?(view, "[data-testid=channel-uncertain]", "1 message may have arrived")

    view |> element(line("[data-tone=warn]")) |> render_click()
    assert has_element?(view, "[data-testid=channel-line]", "Look in the chat before")
    press(view, "channel-line-again")
    drain()
    settled(view)
    refute has_element?(view, "[data-testid=channel-uncertain]")
    assert {"Shop helper", "First"} = ctx.chat |> lines() |> List.last()
  end

  test "a room is held and kept to mentions in its form, and its row says so", ctx do
    view = open(ctx)
    view |> element("[data-testid=channel-room]", "Lena Fischer") |> render_click()
    settled(view)

    view
    |> form("#channel-room-form-1-form", form: %{mentions_only?: true, paused: true})
    |> render_submit()

    settled(view)
    assert %{mentions_only?: true, paused_at: %DateTime{}} = hd(rooms(ctx.chat))
    assert has_element?(view, "[data-testid=channel-room-paused]")
    assert has_element?(view, "[data-testid=channel-room-quiet]")

    view |> element("[data-testid=channel-room]") |> render_click()
    settled(view)
    view |> form("#channel-room-form-2-form", form: %{paused: false}) |> render_submit()
    assert %{mentions_only?: true, paused_at: nil} = hd(rooms(ctx.chat))
  end

  test "a new room appears by itself", ctx do
    view = open(ctx)
    refute has_element?(view, "[data-testid=channel-room]", "Support chat")
    say(ctx.chat, "/ask when do you open", in: group())
    drain()
    settled(view)
    assert has_element?(view, "[data-testid=channel-room]", "Support chat")
  end

  test "who may only look opens a line and changes nothing", ctx do
    answer_with(ctx.chat, :gone)
    send!(ctx, "First")
    reader = create_user_with_permissions!([@read], site_id: ctx.site.id)
    view = open(ctx, reader)
    assert has_element?(view, "[data-testid=channel-failed]")
    refute has_element?(view, "[data-testid=channel-failed-again]")

    view |> element("[data-testid=channel-room]") |> render_click()
    refute has_element?(view, "[data-testid=channel-room-save]")
    view |> element(line("[data-tone=bad]")) |> render_click()
    refute has_element?(view, "[data-testid=channel-line-again]")
    render_click(view, "send_again", %{})
    assert [%{state: :failed}] = deliveries(ctx.chat)
    assert {:error, _refused} = Scope.update(ctx.room, :arrange, %{paused: true}, reader)
  end

  describe "the people of the chat" do
    defp make_code!(view, person) do
      press(view, "channel-head-code")
      settled(view)
      form = "#channel-code-form-1-form"
      view |> form(form) |> render_submit(%{"form" => %{"user_id" => person.id}})
      settled(view)

      view
      |> element("[data-testid=channel-code-copy]")
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.attribute("data-copy")
      |> hd()
    end

    test "a code is shown once, its person appears by themselves, and is unlinked", ctx do
      view = open(ctx)
      assert has_element?(view, "[data-testid=channel-people-none]")
      assert has_element?(view, "[data-testid=channel-number-people]", "0")

      code = make_code!(view, ctx.writer)
      assert has_element?(view, "[data-testid=channel-code]", "/link " <> code)
      refute render(open(ctx)) =~ code

      say(ctx.chat, "/link " <> code)
      drain()
      settled(view)
      person = "[data-testid=channel-person][data-person='#{ctx.writer.id}']"
      assert has_element?(view, person, "Lena Fischer")
      assert has_element?(view, "[data-testid=channel-number-people]", "1")
      refute view |> element("[data-testid=channel-log]") |> render() =~ code

      press(view, "channel-person-unlink")
      render_submit(view, "question_confirm", %{})
      settled(view)
      refute has_element?(view, person)
    end

    test "who may only look links themselves and nobody else, and changes no rule", ctx do
      link!(ctx.chat, ctx.writer)
      reader = create_user_with_permissions!([@read], site_id: ctx.site.id)
      view = open(ctx, reader)
      press(view, "channel-person-unlink")
      refute has_element?(view, "[data-testid=channel-people-none]")
      assert has_element?(view, "[data-testid=channel-rule-work] select[disabled]")

      render_click(view, "rule", %{"account" => ctx.chat.account.id, "work" => "everyone"})
      assert %{work: "editors"} = Rules.of(read(ctx.chat).account)
      assert make_code!(view, reader) =~ ~r/^[\w-]{32}$/
    end

    test "a rule is saved as it is picked, and Undo brings the old one back", ctx do
      view = open(ctx)
      rule = "#channel-rule-work-#{ctx.chat.account.id}"
      view |> form(rule) |> render_change(%{"work" => "linked"})
      assert %{work: "linked", answer: "linked"} = Rules.of(read(ctx.chat).account)
      assert has_element?(view, rule <> " option[value=linked][selected]")

      view |> element("button", "Undo") |> render_click()
      settled(view)
      assert %{work: "editors"} = Rules.of(read(ctx.chat).account)
    end
  end

  test "another site reads none of it", ctx do
    other = create_site!()
    stranger = create_user_with_permissions!([@write], site_id: other.id)
    assert Ash.read!(ChannelRoom, tenant: ctx.site.id, actor: stranger, page: false) == []
    assert Rooms.options(ctx.site.id, stranger) == []
    assert {:error, _refused} = Scope.update(ctx.room, :arrange, %{paused: true}, stranger)
  end
end
