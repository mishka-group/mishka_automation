# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Channels.PracticePageTest do
  @moduledoc """
  The practice chat as a tester uses it (#48): writes as a person, presses a button, sends the last
  request again and with a wrong signature, and chooses how the bot's messages end.
  """

  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.Chat

  alias MishkaAutomation.{ChannelAccount, ChannelEvent, Scope}
  alias MishkaAutomation.Channels.{Accounts, Discord, Message, Practice, Slack}
  alias MishkaAutomation.Channels.Practice.World
  alias MishkaAutomationWeb.Routes

  @write "admin:dashboard:automation:channels:write"

  defp writer(site), do: create_user_with_permissions!([@write], site_id: site.id)
  defp admin(site), do: log_in(build_conn_for_host(), writer(site))

  defp open(conn, query \\ "") do
    {:ok, view, _html} = live(conn, Routes.practice_path() <> query)
    view
  end

  defp write(view, text) do
    view |> form("[data-testid=practice-say] form", form: %{text: text}) |> render_submit()
    render(view)
  end

  defp again(view, sign),
    do: view |> element("[data-testid=practice-again][data-sign=#{sign}]") |> render_click()

  defp said(chat), do: chat |> events() |> Enum.reject(&(&1.state == :kept))

  # The bot's message, as its platform's plugin sends it.
  defp send_card(chat) do
    value = chat |> read() |> Map.fetch!(:account) |> Accounts.value(Practice, "localhost")

    {:ok, message} =
      Message.builder(%{text: "Publish it?", buttons: [%{label: "Approve", action: "yes"}]})

    [payload] = Practice.render(message, value)
    Practice.send(payload, room().id, value)
  end

  defp with_bot(ctx) do
    chat = connect_chat!(ctx, by: writer(ctx.site))
    {:ok, bot} = World.bot(chat.token)
    Map.merge(ctx, %{chat: chat, view: ctx.site |> admin() |> open("?bot=" <> bot.id)})
  end

  test "a bot is made on the page, and says that it listens nowhere yet", ctx do
    view = ctx.site |> admin() |> open()
    assert has_element?(view, "[data-testid=practice-none]")

    view |> element("[data-testid=practice-make]") |> render_click()
    assert has_element?(view, "[data-testid=practice-bot]", "not connected yet")
    refute has_element?(view, "[data-testid=practice-again]")

    write(view, "Hello")
    assert has_element?(view, "[data-testid=practice-status]", "has no address yet")
  end

  test "what a person writes arrives once, however often the chat sends it", ctx do
    %{view: view, chat: chat} = with_bot(ctx)
    write(view, "When do you open?")
    assert has_element?(view, "[data-testid=practice-line]", "When do you open?")
    assert has_element?(view, "[data-testid=practice-status]", "This site took it.")

    again(view, "right")
    assert has_element?(view, "[data-testid=practice-status]", "This site took it.")
    assert [%{text: "When do you open?", repeats: 1}] = said(chat)
  end

  test "a request with a wrong signature or none is refused, and nothing of it is kept", ctx do
    %{view: view, chat: chat} = with_bot(ctx)
    write(view, "Hi")

    for sign <- ~w(wrong none) do
      again(view, sign)
      assert has_element?(view, "[data-testid=practice-status]", "This site refused it")
    end

    assert [%{text: "Hi", repeats: 0}, %{state: :refused, text: nil}, %{state: :refused}] =
             said(chat)
  end

  test "a button under the bot's message is pressed, and how its next ones end is chosen", ctx do
    %{view: view, chat: chat} = with_bot(ctx)
    assert {:ok, id} = send_card(chat)

    view |> element("[data-testid=practice-press]", "Approve") |> render_click()
    assert [%{kind: :press, press_action: "yes", press_message_id: ^id}] = said(chat)

    view |> element("[data-testid=practice-answers][data-with=wait]") |> render_click()
    assert has_element?(view, "[data-testid=practice-answers][data-with=wait][aria-checked=true]")
    assert send_card(chat) == {:wait, 30}
  end

  test "an app of Slack's is made from the manifest of the first step, and its address is tested",
       ctx do
    by = writer(ctx.site)
    conn = log_in(build_conn_for_host(), by)
    {:ok, account} = Scope.create(ChannelAccount, :connect, %{platform: "slack"}, by, ctx.site.id)
    guide = Accounts.guide(account, Slack, "localhost")
    view = open(conn)

    paste = fn text ->
      view
      |> form("[data-testid=practice-make-slack] form", form: %{pasted: text})
      |> render_submit()

      render(view)
    end

    assert paste.("not a manifest") =~ "This is not the manifest of an app."

    paste.(hd(guide.steps).code)
    assert has_element?(view, "[data-testid=practice-bot]", "not connected yet")
    [{token, _bot}] = World.bots(ctx.site.id)
    %{"signing" => signing} = Practice.Slack.keys(token)
    for shown <- [token, signing], do: assert(render(view) =~ shown)

    test_address = fn ->
      view |> element("[data-testid=practice-test-address]") |> render_click()
    end

    # Nothing is believed before the site knows the signing secret.
    test_address.()
    assert has_element?(view, "[data-testid=practice-status]", "This site refused it")

    {:ok, account} = Scope.update(account, :next, %{}, by)
    {:ok, account} = Scope.update(account, :next, %{}, by)
    {:ok, _known} = Scope.update(account, :check, %{values: Practice.Slack.keys(token)}, by)
    test_address.()
    assert has_element?(view, "[data-testid=practice-status]", "This site took it.")
    assert has_element?(view, "[data-testid=practice-bot]", "connected")

    write(view, "/help")
    assert has_element?(view, "[data-testid=practice-status]", "Slack does not send this")
  end

  test "a message of the bot is answered as a reply, or left", ctx do
    %{view: view, chat: chat} = with_bot(ctx)
    assert {:ok, id} = send_card(chat)
    view |> element("[data-testid=practice-answer]") |> render_click()
    assert has_element?(view, "[data-testid=practice-answering]", "Publish it?")
    write(view, "Yes, please")
    assert [%{reply_to: ^id, text: "Yes, please"}] = said(chat)
    refute has_element?(view, "[data-testid=practice-answering]")

    view |> element("[data-testid=practice-answer]") |> render_click()
    view |> element("[data-testid=practice-answer-no-more]") |> render_click()
    write(view, "Something else")
    assert %{reply_to: nil} = chat |> said() |> List.last()
  end

  test "the form that a button opens on Discord is filled in and sent", ctx do
    chat = connect_chat!(ctx, by: writer(ctx.site), plays: "discord")
    asks = %{label: "Reject", action: "c:x:no", asks: :why}
    {:ok, message} = Message.builder(%{text: "Publish it?", buttons: [asks]})
    value = chat |> read() |> Map.fetch!(:account) |> Accounts.value(Discord, "localhost")
    200 = say(chat, "/ask hi")
    [payload] = Discord.render(message, value)
    {:ok, _id} = Discord.send(payload, "241", value)

    {:ok, bot} = World.bot(chat.token)
    view = ctx.site |> admin() |> open("?bot=" <> bot.id)
    view |> element("[data-testid=practice-press]", "Reject") |> render_click()
    assert has_element?(view, "[data-testid=practice-answering]", "Why?")
    write(view, "Too dark")

    assert %{kind: :press, press_action: "c:x:no", text: "Too dark"} =
             chat |> said() |> List.last()

    refute has_element?(view, "[data-testid=practice-answering]")
  end

  test "an application of Discord's is given its address, and a message is given to the team",
       ctx do
    by = writer(ctx.site)
    conn = log_in(build_conn_for_host(), by)

    {:ok, account} =
      Scope.create(ChannelAccount, :connect, %{platform: "discord"}, by, ctx.site.id)

    guide = Accounts.guide(account, Discord, "localhost")
    view = open(conn)
    view |> element("[data-testid=practice-make-discord]") |> render_click()
    [{token, _bot}] = World.bots(ctx.site.id)
    keys = Practice.Discord.keys(token)
    for {_name, value} <- keys, do: assert(render(view) =~ value)

    paste = fn text ->
      view
      |> form("[data-testid=practice-address] form", form: %{pasted: text})
      |> render_submit()

      render(view)
    end

    # Nothing is believed before the site knows the public key.
    address = Enum.at(guide.steps, 2).code
    assert paste.(address) =~ "This address did not pass the test"

    {:ok, account} = Scope.update(account, :next, %{}, by)
    {:ok, account} = Scope.update(account, :check, %{values: keys}, by)
    {:ok, _waits} = Scope.update(account, :next, %{}, by)
    paste.(address)
    refute has_element?(view, "[data-testid=practice-bot]", "not connected yet")

    write(view, "Hi there")
    assert has_element?(view, "[data-testid=practice-status]", "Discord does not send this")

    write(view, "/ask when?")
    assert has_element?(view, "[data-testid=practice-line]", "> when?")
    assert has_element?(view, "[data-testid=practice-status]", "This site took it.")

    view |> element("li:first-child [data-testid=practice-give]") |> render_click()
    assert has_element?(view, "[data-testid=practice-line]", "The team has this message now.")
  end

  test "another site sees neither the bot nor what was written to it", ctx do
    %{chat: chat} = with_bot(ctx)
    write(open(admin(ctx.site)), "Hi")
    other = create_site!()

    assert [%{text: "Hi"}] = said(chat)
    assert World.bots(other.id) == []
    assert Ash.read!(ChannelEvent, tenant: other.id, authorize?: false) == []
  end
end
