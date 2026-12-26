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
  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.Bots.Mail
  alias MishkaAutomation.{ChannelRoom, Channels, ChannelSocket, Scope, Wait}
  alias MishkaAutomation.Channels.{Passed, Rooms, Rules}
  alias MishkaAutomation.Channels.Practice.World
  alias MishkaAutomation.Test.BotDesk
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite

  @channel Routes.channel_path("practice")
  @write "admin:dashboard:automation:channels:write"
  @read "admin:dashboard:automation:channels"

  setup ctx do
    writer = create_user_with_permissions!([@write], site_id: ctx.site.id)
    chat = connect_chat!(ctx, by: writer)
    [room] = rooms(chat)
    %{writer: writer, chat: chat, room: room}
  end

  defp open(ctx, user \\ nil, path \\ @channel) do
    {:ok, view, _html} =
      build_conn_for_host() |> log_in(user || ctx.writer) |> live(path)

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

  defp held(id), do: line("[data-line=card-#{id}]")

  # A workflow that answers whoever writes to the bot of `chat` with `text`.
  defp answers_with!(owner, chat, text) do
    draft = %{
      "meta" => %{"name" => "Orders"},
      "triggers" => [
        %{"type" => "chat", "settings" => %{"channel" => Rooms.account_key(chat.account.id)}}
      ],
      "groups" => [%{"key" => "one", "name" => "One"}],
      "steps" => [
        %{
          "id" => "one",
          "group" => "one",
          "type" => "cms.send_message",
          "name" => "Answer",
          "settings" => %{"channel" => "room.here", "text" => text}
        }
      ]
    }

    published_workflow!(%{project_id: owner.project.id, draft: draft}, opts(owner))
  end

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

  test "a bot's answer that waits is in the log with whom it waits for, and opens the mailbox",
       ctx do
    owner = automation_site(%{site: ctx.site})
    bot = BotDesk.bot!(owner, %{name: "Desk bot", tools: []})

    {:ok, item} =
      Mail.hear(ctx.site.id, %{
        bot_id: bot.id,
        text: "my secret order",
        kind: :question,
        wake: false,
        room: ctx.room.id,
        guest: ctx.chat.account.id <> ":41",
        guest_name: "Lena Fischer",
        event_key: ctx.chat.account.id <> ":e1"
      })

    view = open(ctx, owner.admin)
    waits = fn id -> line("[data-line=item-#{id}]") end
    refute has_element?(view, waits.(item.id))

    item
    |> Ash.Changeset.for_update(:introduced, %{}, tenant: ctx.site.id, authorize?: false)
    |> Ash.Changeset.force_change_attributes(%{state: :draft, answer: "Our secret answer"})
    |> Ash.update!()

    settled(view)
    words = view |> element(waits.(item.id)) |> render() |> unmarked()
    assert words =~ "the answer to Lena Fischer"
    assert words =~ "waits for whoever answers for Desk bot"
    view |> element(waits.(item.id)) |> render_click()
    assert has_element?(view, "[data-testid=channel-line]", "a person looks first")
    path = Routes.bot_path(bot.id, "mail")
    assert has_element?(view, "[data-testid=channel-line-mailbox][href='#{path}']")
    refute render(view) =~ "secret"

    reader = create_user_with_permissions!([@read], site_id: ctx.site.id)
    theirs = open(ctx, reader)
    theirs |> element(waits.(item.id)) |> render_click()
    refute has_element?(theirs, "[data-testid=channel-line-mailbox]")

    other = automation_site(%{})
    connect_chat!(other)
    accounts = Passed.accounts(other.site.id, other.admin)
    assert Passed.list(accounts, other.admin, "waits", 30) == []
    assert Passed.fetch(accounts, other.admin, "item-" <> item.id) == nil
  end

  test "an answer that waits for a person is in the log with whom it waits for, and opens its card",
       ctx do
    owner = automation_site(%{site: ctx.site})
    chat = step(ctx.chat, :rule, owner.admin, %{work: "everyone", reply: "ask"})
    answers_with!(owner, chat, "Our secret answer")
    view = open(ctx, owner.admin)
    say(ctx.chat, "my secret order")
    drain()
    settled(view)
    [%{id: id} = card] = Ash.read!(Wait, tenant: ctx.site.id, authorize?: false)

    words = view |> element(held(id)) |> render() |> unmarked()
    assert words =~ "the answer to Lena Fischer"
    assert words =~ "waits for Anyone in the project"
    press(view, "channel-log-view-refused")
    settled(view)
    refute has_element?(view, held(id))
    press(view, "channel-log-view-waits")
    settled(view)
    view |> element(held(id)) |> render_click()
    assert has_element?(view, "[data-testid=channel-line]", "a person looks first")
    path = Routes.decisions_path(id)
    assert has_element?(view, "[data-testid=channel-line-card][href='#{path}']")
    refute render(view) =~ "secret"

    # Who reads the chats and not the decisions sees that it waits, and no way to the card.
    reader = create_user_with_permissions!([@read], site_id: ctx.site.id)
    theirs = open(ctx, reader)
    theirs |> element(held(id)) |> render_click()
    assert has_element?(theirs, "[data-testid=channel-line]", "a person looks first")
    refute has_element?(theirs, "[data-testid=channel-line-card]")

    # Another site's log has no such line, whatever id it is asked for.
    other = automation_site(%{})
    connect_chat!(other)
    [_one] = accounts = Passed.accounts(other.site.id, other.admin)
    assert Passed.list(accounts, other.admin, "waits", 30) == []
    assert Passed.fetch(accounts, other.admin, "card-" <> id) == nil

    MishkaAutomation.answer_wait!(card, %{"answer" => "approved"}, opts(owner))
    drain()
    settled(view)
    refute has_element?(view, held(id))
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
    view |> element(line("[data-tone=bad]")) |> render_click()
    assert has_element?(view, "[data-testid=channel-line]", "does not match the secret")

    press(view, "channel-log-view-waits")
    settled(view)
    assert has_element?(view, "[data-testid=channel-log-none]")
  end

  test "its numbers, its rooms and when it was heard last are of now, also once it is disconnected",
       ctx do
    boss = create_user_with_permissions!(["*"], site_id: ctx.site.id)
    team = BotDesk.team!(%{site: ctx.site, admin: boss}, name: "Support")
    {:ok, _room} = Scope.update(ctx.room, :arrange, %{team_id: team.id}, boss)

    link!(ctx.chat, ctx.writer)
    say(ctx.chat, "/ask hello", in: group())
    drain()
    view = open(ctx)

    assert view |> element("[data-testid=channel-number-teams]") |> render() =~
             ~r/>\s*Support\s*</

    assert view |> element("[data-testid=channel-number-rooms]") |> render() |> unmarked() =~
             "groups 1, channels 0, private chats 1"

    assert has_element?(view, "[data-testid=channel-last-heard] time")
    pill = "[data-testid=channel-room-replies]"
    assert has_element?(view, pill, "Replies alone")

    # Another tab makes the rule stricter.
    step(ctx.chat, :rule, ctx.writer, %{reply: "ask"})
    settled(view)
    settled(view)
    assert has_element?(view, pill, "Asks first")
    refute has_element?(view, pill, "Replies alone")

    step(ctx.chat, :disconnect, ctx.writer, %{why: "Moved"})
    settled(view)
    settled(view)
    assert has_element?(view, "[data-testid=channel-number-rooms]", "0")
    assert has_element?(view, "[data-testid=channel-number-people]", "0")
    assert has_element?(view, "[data-testid=channel-room-off]", "not connected")
    assert has_element?(view, "[data-testid=channel-person-off]", "not connected")
    assert has_element?(view, "[data-testid=channel-log-live]", "Not connected")

    # The one that works stands above the one that ended before it.
    connect_chat!(ctx, by: ctx.writer)
    view = open(ctx)
    row = "[data-testid=channel-account]"
    assert has_element?(view, row <> ":first-child", "Pause")
    assert has_element?(view, row <> ":last-child", "Connect it again")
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

  test "a team lives in a room and an answer there asks first, for a site admin and a master",
       ctx do
    boss = create_user_with_permissions!(["*"], site_id: ctx.site.id)
    %{id: team_id, name: name} = BotDesk.team!(%{site: ctx.site, admin: boss})
    master = create_user_with_permissions!(["*"], site_id: nil)
    :ok = AdminSite.keep(master, ctx.site.id)

    for {who, reply} <- [
          {ctx.writer, "ask"},
          {master, "never"}
        ] do
      view = open(ctx, who)
      view |> element("[data-testid=channel-room]") |> render_click()
      settled(view)
      form = "#channel-room-form-1-form"

      view
      |> form(form, form: %{reply: reply})
      |> render_submit(%{"form" => %{"team_id" => team_id}})

      settled(view)
      assert %{team_id: ^team_id, reply: ^reply} = hd(rooms(ctx.chat))
      assert has_element?(view, "[data-testid=channel-room-lives]", name)
      assert has_element?(view, "[data-testid=channel-number-teams]", "1")
    end

    assert has_element?(open(ctx), "[data-testid=channel-room-replies]", "Never replies")
  end

  test "how an answer goes out, and its limits, are picked on the page", ctx do
    view = open(ctx)
    id = ctx.chat.account.id
    view |> form("#channel-rule-reply-#{id}") |> render_change(%{"reply" => "never"})
    view |> form("#channel-rule-a_writer-#{id}") |> render_change(%{"a_writer" => "7"})
    assert %{reply: "never", a_writer: 7, a_room: 200} = Rules.of(read(ctx.chat).account)

    view |> form("#channel-rule-a_writer-#{id}") |> render_change(%{"a_writer" => ""})
    assert %{a_writer: 7} = Rules.of(read(ctx.chat).account)
  end

  test "who may ask and for how long a message is kept are picked, and Undo brings both back",
       ctx do
    id = ctx.chat.account.id
    master = create_user_with_permissions!(["*"], site_id: nil)

    :ok = AdminSite.keep(master, ctx.site.id)

    for who <- [ctx.writer, master] do
      view = open(ctx, who)
      view |> form("#channel-rule-ask-#{id}") |> render_change(%{"ask" => "linked"})
      view |> form("#channel-rule-keep_days-#{id}") |> render_change(%{"keep_days" => "14"})
      assert %{keep_days: 14} = read(ctx.chat).account
      assert has_element?(view, "#channel-rule-keep_days-#{id} input[value='14']")

      view |> form("#channel-rule-keep_days-#{id}") |> render_change(%{"keep_days" => "900"})
      assert %{keep_days: 14} = read(ctx.chat).account

      view |> element("button", "Undo") |> render_click()
      settled(view)
      assert %{keep_days: 90, rules: %{"ask" => "linked"}} = read(ctx.chat).account
      view |> form("#channel-rule-ask-#{id}") |> render_change(%{"ask" => "everyone"})
    end

    # This platform tells nobody's roles.
    view = open(ctx)
    refute has_element?(view, "#channel-rule-ask-#{id} option[value=role]")
    refute has_element?(view, "[data-testid=channel-rule-roles]")
    render_click(view, "roles", %{"id" => id})
    refute has_element?(view, "[data-testid=channel-roles-save]")
  end

  describe "the roles of a Discord server" do
    setup ctx do
      %{chat: connect_chat!(ctx, by: ctx.writer, plays: "discord")}
    end

    defp open_discord(who) do
      {:ok, view, _html} =
        build_conn_for_host() |> log_in(who) |> live(Routes.channel_path("discord"))

      settled(view)
      view
    end

    defp picked(ctx), do: Enum.map(Rules.of(read(ctx.chat).account).roles, & &1.name)

    @editors {"9000000000000000071", "Editors"}
    @moderators {"9000000000000000072", "Moderators"}

    # Presses `roles` in the open list, on or off, and saves the form.
    defp save_roles(view, roles) do
      render_async(view)

      for {id, label} <- roles do
        view
        |> element("[id^=multi-select-channel-roles-form][id$=-roles]")
        |> render_hook("relation_toggle", %{"filter" => "roles", "id" => id, "label" => label})
      end

      view |> element("form[id^=channel-roles-form-]") |> render_submit()
      settled(view)
    end

    test "are asked for when a rule goes by one, picked, and taken off again", ctx do
      id = ctx.chat.account.id
      view = open_discord(ctx.writer)
      view |> form("#channel-rule-ask-#{id}") |> render_change(%{"ask" => "role"})
      assert has_element?(view, "[data-testid=channel-rule-roles]", "nobody is let in")
      save_roles(view, [@editors])
      assert picked(ctx) == ["Editors"]
      assert has_element?(view, "[data-testid=channel-rule-roles]", "Editors")
      refute has_element?(view, "[data-testid=channel-roles-window]")

      view |> element("button", "Undo") |> render_click()
      settled(view)
      assert picked(ctx) == []
      assert %{ask: "role"} = Rules.of(read(ctx.chat).account)

      press(view, "channel-roles-pick")
      save_roles(view, [@editors, @moderators])
      assert picked(ctx) == ["Editors", "Moderators"]

      :ok = World.given(ctx.chat.token, %{roles: []})
      press(view, "channel-roles-pick")
      assert render_async(view) =~ "gone from the server"
      save_roles(view, [@editors, @moderators])
      assert picked(ctx) == []
    end

    test "that nobody there has are never kept, and a chat that is down says so", ctx do
      view = open_discord(ctx.writer)
      press(view, "channel-roles-pick")
      save_roles(view, [{"9000000000000000099", "Owners"}])
      assert picked(ctx) == []

      answer_with(ctx.chat, :denied)
      press(view, "channel-roles-pick")
      assert render_async(view) =~ "does not know this bot token"
      answer_with(ctx.chat, :ok)
      press(view, "channel-roles-again")
      render_async(view)
      assert has_element?(view, "[data-testid=channel-roles-save]")
    end

    test "are only read by who may not change the chats", ctx do
      reader = create_user_with_permissions!([@read], site_id: ctx.site.id)
      view = open_discord(reader)
      refute has_element?(view, "[data-testid=channel-roles-pick]")
      render_click(view, "roles", %{"id" => ctx.chat.account.id})
      refute has_element?(view, "[data-testid=channel-roles-window]")
    end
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

    test "the page says how the account is, and which rules nobody picks here", ctx do
      view = open(ctx)
      assert has_element?(view, "[data-testid=channel-state]", "Connected")
      fixed = "[data-testid=channel-rule-fixed]"
      assert has_element?(view, fixed, "write to one person alone")
      assert has_element?(view, fixed, "Every other message of a group")
      refute has_element?(view, fixed <> " select")

      step(ctx.chat, :pause, ctx.writer)
      settled(view)
      assert has_element?(view, "[data-testid=channel-state]", "Paused")

      press(view, "channel-people-code")
      settled(view)
      assert has_element?(view, "#channel-code-form-1-form")
    end

    test "a code for whoever has it is an address to hand out, waits in the list, and is ended there",
         ctx do
      master = create_user_with_permissions!(["*"])
      :ok = AdminSite.keep(master, ctx.site.id)

      for user <- [ctx.writer, master] do
        view = open(ctx, user)
        assert has_element?(view, "[data-testid=channel-codes-none]")
        press(view, "channel-head-code")
        settled(view)
        form = "#channel-code-form-1-form"
        view |> form(form, %{"form" => %{"whom" => "any"}}) |> render_change()
        refute has_element?(view, form <> " [name='form[email]']")

        view
        |> form(form, %{"form" => %{"whom" => "any", "uses" => "20"}})
        |> render_submit()

        settled(view)
        assert has_element?(view, "[data-testid=channel-code]", "/automation/link?code=")
        settled(view)
        row = "[data-testid=channel-code-row][data-for=any]"
        assert has_element?(view, row, "Whoever has the code")

        assert view |> element("[data-testid=channel-code-uses]") |> render() |> unmarked() =~
                 "0 of 20 used"

        press(view, "channel-code-end")
        render_submit(view, "question_confirm", %{})
        settled(view)
        refute has_element?(view, row)
      end
    end

    test "a code may go by email too, and the form says why when the site sends none", ctx do
      view = open(ctx)
      press(view, "channel-head-code")
      settled(view)

      view
      |> form("#channel-code-form-1-form", %{"form" => %{"email" => "true"}})
      |> render_submit()

      settled(view)
      assert has_element?(view, "[data-testid=channel-code-mailed]", to_string(ctx.writer.email))
      assert has_element?(view, "[data-testid=channel-code-row][data-for='#{ctx.writer.id}']")

      {:ok, _none} = MishkaCmsCore.Settings.put("mailer.provider", "none", site_id: ctx.site.id)
      view = open(ctx)
      press(view, "channel-head-code")
      settled(view)
      assert has_element?(view, "#channel-code-form-1-form", "This site can send no email now.")
    end

    test "a rule is saved as it is picked, and Undo brings the old one back", ctx do
      view = open(ctx)
      rule = "#channel-rule-work-#{ctx.chat.account.id}"
      html = view |> form(rule) |> render_change(%{"work" => "linked"})
      said = html |> LazyHTML.from_fragment() |> LazyHTML.text() |> unmarked()
      assert said =~ ~r/Saved: "[^"]+" is "Linked people" now\./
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

  describe "a kept connection" do
    setup ctx do
      discord = connect_chat!(ctx, by: ctx.writer, plays: "discord")
      %{discord: step(discord, :listen, ctx.writer, %{way: "mentions"})}
    end

    # What the connection of the account writes of itself.
    defp tell(%{discord: %{account: account}}, stands) do
      row =
        Map.merge(
          %{account_id: account.id, link_id: account.id, since: DateTime.utc_now()},
          stands
        )

      ChannelSocket
      |> Ash.Changeset.for_create(:tell, row,
        tenant: account.site_id,
        context: %{private: %{ash_oban?: true}}
      )
      |> Ash.create!()
    end

    defp said(view) do
      settled(view)
      view |> element("[data-testid=channel-socket]") |> render() |> unmarked()
    end

    test "is told in a sentence, as it changes", ctx do
      view = open(ctx, nil, Routes.channel_path("discord"))
      assert said(view) =~ "Connecting to Discord"
      assert has_element?(view, "[data-testid=channel-arrives]", "keeps a connection")

      tell(ctx, %{state: :ready})
      assert said(view) =~ "One connection is kept open since"

      in_seconds = &DateTime.add(DateTime.utc_now(), &1)
      tell(ctx, %{state: :reconnecting, next_at: in_seconds.(5)})
      assert said(view) =~ "Discord tells what was missed"
      tell(ctx, %{state: :reconnecting, next_at: in_seconds.(300)})
      assert said(view) =~ "Discord cannot be reached. It is tried again at"
      tell(ctx, %{state: :resting, next_at: in_seconds.(3_600)})
      assert said(view) =~ "allows no new connection until"
      refute has_element?(view, "[data-testid=channel-socket-again]")
    end

    test "that stopped says why, and is tried again by a press", ctx do
      tell(ctx, %{state: :stopped, why: "intents", code: 4_014})
      view = open(ctx, nil, Routes.channel_path("discord"))
      assert said(view) =~ "does not allow this account what the connection asks for"
      press(view, "channel-socket-again")
      assert said(view) =~ "Connecting to Discord"

      tell(ctx, %{state: :stopped, why: "servers", code: 4_011})
      assert said(view) =~ "too many servers"
      tell(ctx, %{state: :stopped, why: "ours", code: 4_013})
      assert said(view) =~ "with its number 4013"
    end

    test "is not spoken of while only commands are heard", ctx do
      step(ctx.discord, :listen, ctx.writer, %{way: "commands"})
      view = open(ctx, nil, Routes.channel_path("discord"))
      refute has_element?(view, "[data-testid=channel-socket]")
      refute has_element?(view, "[data-testid=channel-arrives]", "keeps a connection")
    end

    test "stands on the connect page too, where the way is chosen", ctx do
      {:ok, view, _html} =
        build_conn_for_host()
        |> log_in(ctx.writer)
        |> live(Routes.channel_connect_path("discord") <> "?account=" <> ctx.discord.account.id)

      assert said(view) =~ "Connecting to Discord"
      assert render(view) =~ "one connection kept open"
      tell(ctx, %{state: :ready})
      assert said(view) =~ "One connection is kept open since"
      view |> element("[data-testid=connect-way][data-way=commands]") |> render_click()
      refute has_element?(view, "[data-testid=channel-socket]")
    end

    test "has no button for who may only look", ctx do
      tell(ctx, %{state: :stopped, why: "intents", code: 4_014})
      reader = create_user_with_permissions!([@read], site_id: ctx.site.id)
      view = open(ctx, reader, Routes.channel_path("discord"))
      assert said(view) =~ "does not allow this account"
      refute has_element?(view, "[data-testid=channel-socket-again]")
    end
  end
end
