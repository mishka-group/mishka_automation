# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.OwnCardsTest do
  @moduledoc """
  A decision card in a person's own chat (ADR 0096): who gets it, who turns it off, what it says of the card,
  and an answer that wants words, on each platform.
  """

  # serve_localhost!/1 caches the master site for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]
  import MishkaAutomation.Test.Chat
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.{ChannelDelivery, ChannelIdentity, Run, Scope, Wait}
  alias MishkaAutomation.Channels.Cards
  alias MishkaAutomation.Channels.Practice.World
  alias MishkaAutomation.Decisions.{Audience, Notices, Settings}
  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Resources.Preparations.Veiled
  alias MishkaCmsCore.Notify
  alias MishkaCmsCore.Settings, as: CoreSettings

  @omar %{id: "42", name: "Omar Haddad"}

  setup :serve_localhost!
  setup :automation_site

  # Lena is the site's admin, linked in her own chat with the bot.
  setup ctx do
    chat = connect_chat!(ctx, plays: ctx[:plays] || "practice")
    link!(chat, ctx.admin)
    if ctx[:plays] == "discord", do: a_second_later!()
    %{chat: chat}
  end

  defp ask(ctx, more \\ %{}, type \\ "approval") do
    settings = %{
      "prompt" => "Publish it?",
      "title" => "The mug",
      "body" => "Blue mugs",
      "answered_by" => ["user:" <> ctx.admin.id]
    }

    [
      %{
        "id" => "ask",
        "group" => "one",
        "type" => type,
        "name" => "Ask",
        "settings" => Map.merge(settings, more)
      }
    ]
  end

  defp question(ctx, field),
    do: ask(ctx, %{"form" => %{"fields" => [Map.put(field, "name", "size")]}}, "question")

  defp later,
    do: %{
      "id" => "later",
      "group" => "one",
      "type" => "delay",
      "name" => "Print the mug",
      "settings" => %{"seconds" => 1}
    }

  defp asks!(ctx, steps, pipes \\ []) do
    draft = %{
      "meta" => %{"name" => "Publish"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => Enum.map(steps, &%{"key" => &1["id"], "name" => &1["name"]}),
      "steps" => Enum.map(steps, &Map.put(&1, "group", &1["id"])),
      "pipes" => pipes
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(%{workflow_id: at_level!(workflow, 4).id}, opts(ctx))
    drain()
    a_second_later!()
    run
  end

  # Telegram and Discord take one message a second in a room: as if that second went by.
  defp a_second_later! do
    past = DateTime.add(DateTime.utc_now(), -5)
    MishkaAutomation.Repo.update_all(ChannelDelivery, set: [sent_at: past])
    drain(scheduled: DateTime.add(DateTime.utc_now(), 5))
  end

  defp card_line(ctx) do
    {:ok, bot} = World.bot(ctx.chat.token)
    lines = get_in(bot.rooms, [room().id, :lines]) || []
    Enum.find(lines, &(&1.from[:bot?] && &1.text =~ "The mug"))
  end

  defp labels(line), do: Enum.map(line.buttons, & &1["label"])
  defp said(ctx), do: ctx.chat |> lines() |> List.last() |> elem(1)

  defp press!(ctx, label, opts \\ []) do
    200 = press_button(ctx.chat, label, opts)
    drain()
    a_second_later!()
  end

  defp write!(ctx, text, opts \\ []) do
    200 = answer_bot(ctx.chat, text, opts)
    drain()
    a_second_later!()
  end

  # A rejection also makes the card that asks whether its reason is kept as a lesson.
  defp card(ctx) do
    [card] =
      Wait
      |> Ash.read!(tenant: ctx.site.id, authorize?: false, page: false)
      |> Enum.filter(&(&1.purpose == :step and &1.kind == :decision))

    card
  end

  defp run(ctx, %{id: id}), do: Ash.get!(Run, id, tenant: ctx.site.id, authorize?: false)

  describe "who gets it" do
    test "the person it asks, in their own chat, with what is asked and what a yes does", ctx do
      edge = %{"from" => "ask", "to" => "later"}
      asks!(ctx, ask(ctx) ++ [later()], [edge])

      line = card_line(ctx)
      assert ["Approve", "Reject" | _link] = labels(line)
      assert line.text =~ "Publish it?"
      assert line.text =~ "Blue mugs"
      assert line.text =~ "After a yes: Print the mug."

      press!(ctx, "Approve")
      assert %{state: :answered, answered_in: "practice"} = card(ctx)
      assert card_line(ctx).buttons == []
      assert card_line(ctx).text =~ "Approved by"
    end

    test "the link step says so in one line", ctx do
      assert Enum.any?(lines(ctx.chat), fn {_who, text} ->
               text =~ "Cards for you also arrive in this chat."
             end)
    end

    test "nobody whom it does not ask, no guest and no other site", ctx do
      other = create_user_with_permissions!([], site_id: ctx.site.id)
      link!(ctx.chat, other, as: @omar)
      say(ctx.chat, "hello", as: %{id: "77", name: "A guest"}, in: own("77"))
      drain()
      asks!(ctx, ask(ctx))
      theirs = for id <- ["42", "77"], {_who, text} <- lines(ctx.chat, in: own(id)), do: text
      refute Enum.any?(theirs, &(&1 =~ "The mug"))

      elsewhere = automation_site(%{})
      asks!(elsewhere, ask(elsewhere, %{"title" => "Their cup"}))
      refute Enum.any?(lines(ctx.chat), fn {_who, text} -> text =~ "Their cup" end)
    end

    test "nobody any more once their account is unlinked", ctx do
      [identity] = Ash.read!(ChannelIdentity, tenant: ctx.site.id, authorize?: false, page: false)
      :ok = Scope.destroy(identity, :unlink, ctx.admin)
      asks!(ctx, ask(ctx))
      assert card_line(ctx) == nil
    end
  end

  describe "who turns it off" do
    test "the site, for all", ctx do
      {:ok, _kept} =
        CoreSettings.put(Settings.keys().channels, ["admin"], site_id: ctx.site.id)

      asks!(ctx, ask(ctx))
      assert card_line(ctx) == nil
    end

    test "a workflow, for its cards", ctx do
      draft = %{
        "meta" => %{"name" => "Publish"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "one", "name" => "One"}],
        "steps" => ask(ctx)
      }

      workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
      assert workflow.cards_in_chat
      {:ok, _off} = Scope.update(workflow, :update_settings, %{cards_in_chat: false}, ctx.admin)
      start_run!(%{workflow_id: at_level!(workflow, 4).id}, opts(ctx))
      drain()
      assert card(ctx).state == :open
      assert card_line(ctx) == nil
    end

    test "a person, for themself, from the chat, and on again", ctx do
      key = Notify.user_setting_key(Settings.chat_pref())
      say(ctx.chat, "/cards off")
      drain()
      assert said(ctx) =~ "No card comes to your own chat"
      assert CoreSettings.get_user(key, ctx.admin.id, true) == false
      asks!(ctx, ask(ctx))
      assert card_line(ctx) == nil

      say(ctx.chat, "cards on")
      drain()
      assert said(ctx) =~ "arrive in your own chat"
      assert CoreSettings.get_user(key, ctx.admin.id, true) == true
    end

    @tag plays: "slack"
    test "Slack keeps a text with a slash for itself, so there the words stand without it", ctx do
      assert unmarked(said(ctx)) =~ "Write cards off,"
      say(ctx.chat, "cards off")
      drain()
      a_second_later!()
      assert unmarked(said(ctx)) =~ "Write cards on to have them here again"
    end

    test "a guest turns nothing off", ctx do
      say(ctx.chat, "/cards off", as: @omar, in: own("42"))
      drain()
      assert ctx.chat |> lines(in: own("42")) |> List.last() |> elem(1) =~ "is not linked"
    end
  end

  describe "what stays in the site" do
    test "a text with a key, an address or a link that leaves is left out, and the card says so",
         ctx do
      secret = "sk_" <> String.duplicate("live4242", 4)

      for {text, title} <- [
            {"The key is " <> secret, "The mug one"},
            {"Ask lena.fischer@mugs.shop about it", "The mug two"},
            {"See https://elsewhere.shop/mug", "The mug three"}
          ] do
        asks!(ctx, ask(ctx, %{"title" => title, "body" => text}))
        {_who, said} = ctx.chat |> lines() |> Enum.find(fn {_who, said} -> said =~ title end)
        refute said =~ text
        assert said =~ "The rest of it is in the admin."
      end
    end

    test "a draft in HTML is its first plain words, never its tags", ctx do
      html =
        "<h1>Mugs</h1><script>alert(1)</script><p>" <> String.duplicate("blue ", 200) <> "</p>"

      asks!(ctx, ask(ctx, %{"body" => html}))
      line = card_line(ctx)
      assert line.text =~ "Mugs blue"
      refute line.text =~ "<h1>"
      refute line.text =~ "alert"
      assert String.length(line.text) < 700
      assert line.text =~ "The rest of it is in the admin."
    end
  end

  describe "an agent's call about a record" do
    test "says its words to the person it acts as", ctx do
      hub_card!(ctx, ctx.admin)
      drain()
      assert %{text: text} = line = card_line(ctx)
      assert "**Claude Code (access key claude-code) wants to change " <> _the_page = text
      assert text =~ "Blue mugs"
      assert text =~ "answered in the admin only"
      assert labels(line) -- ["Open it in the admin"] == []
    end

    test "says to anybody else it asks what kind of record an agent wants to change, open and ended",
         ctx do
      writer = create_user_with_permissions!([], site_id: ctx.site.id)
      card = hub_card!(ctx, writer, ctx.admin)
      drain()
      assert said(ctx) =~ "An agent wants to change a page"
      assert said(ctx) =~ "The rest of it is in the admin."
      refute said(ctx) =~ ~r/mug|claude/i

      card
      |> Ash.Changeset.for_update(:expire, %{}, tenant: ctx.site.id, authorize?: false)
      |> Ash.update!()

      drain()
      a_second_later!()
      {:ok, bot} = World.bot(ctx.chat.token)
      lines = for %{from: %{bot?: true}, text: text} <- bot.rooms[room().id].lines, do: text
      assert Enum.any?(lines, &(&1 =~ "Nobody answered in time."))
      refute Enum.any?(lines, &(&1 =~ ~r/mug/i))
    end

    test "ends with the agent's key, and the chat says so", ctx do
      ctx
      |> hub_card!(ctx.admin)
      |> tap(fn _card -> drain() end)
      |> Ash.Changeset.for_update(:client_gone, %{how: "revoked"},
        tenant: ctx.site.id,
        authorize?: false
      )
      |> Ash.update!()

      drain()
      a_second_later!()
      {:ok, bot} = World.bot(ctx.chat.token)
      lines = for %{from: %{bot?: true}, text: text} <- bot.rooms[room().id].lines, do: text
      assert Enum.any?(lines, &(&1 =~ "The key this agent used was revoked."))
    end
  end

  describe "an agent's call about something only one person may read" do
    test "is in the chat of that person, with its words", ctx do
      hub_card!(ctx, ctx.admin, nil, %{"own" => true, "own_of" => "Lena"})
      drain()
      assert card_line(ctx).text =~ "Blue mugs"
    end

    test "is in nobody else's chat, whom it asks or was given to", ctx do
      writer = create_user_with_permissions!([], site_id: ctx.site.id)
      before = lines(ctx.chat)
      card = hub_card!(ctx, writer, ctx.admin, %{"own" => true, "own_of" => "Omar"})
      drain()
      Cards.to_people(%{card | given_to_id: ctx.admin.id}, :given)
      drain()
      assert lines(ctx.chat) == before
      refute Notices.whole_for?(%{card | given_to_id: ctx.admin.id}, ctx.admin.id)
    end

    test "leaves the chat of anybody else once its note became one person's own", ctx do
      writer = create_user_with_permissions!([], site_id: ctx.site.id)

      made = [actor: ctx.admin, tenant: ctx.site.id]
      memory = made |> Generator.knowledge_memory() |> Generator.generate()
      shared = Generator.knowledge_note([memory_id: memory.id, scope: :site] ++ made)
      note = Generator.generate(shared)

      assert note.scope == :site

      about = %{"section" => "knowledge", "id" => note.id, "title" => "The mug"}
      card = hub_card!(ctx, writer, ctx.admin, %{"own" => false, "about" => about})
      drain()
      refute Audience.own?(card)
      assert said(ctx) =~ "An agent wants to change a"
      refute said(ctx) =~ ~r/mug/i

      Ash.Seed.update!(note, %{scope: :personal, owner_id: writer.id})
      assert Audience.own?(card)

      card
      |> Ash.Changeset.for_update(:expire, %{}, tenant: ctx.site.id, authorize?: false)
      |> Ash.update!()

      drain()
      a_second_later!()
      assert said(ctx) == "This card is in the admin alone now."
    end
  end

  test "a card that asks to share a note names no note to whoever is there" do
    told =
      Veiled.for_anyone(%Wait{
        purpose: :share,
        title: "Share “Refund rules” with the whole site",
        decision: %{
          "to" => "site",
          "title" => "Share “Refund rules” with the whole site",
          "prompt" => "Share “Refund rules”?",
          "subject" => "Refund rules",
          "note_id" => Ash.UUID.generate()
        }
      })

    assert told.title == "A note asks to be shared with everyone on this site"
    refute inspect(told.decision) =~ ~r/refund|note_id/i
  end

  describe "an answer that wants words" do
    test "a reason is asked for, and the answer to that message is it", ctx do
      run = asks!(ctx, ask(ctx))
      press!(ctx, "Reject")
      assert card(ctx).state == :open
      assert said(ctx) =~ "Why?"

      write!(ctx, "The photo is blurred")

      assert %{
               state: :answered,
               answer: %{"answer" => "rejected", "note" => "The photo is blurred"}
             } =
               card(ctx)

      refute run(ctx, run).state == :waiting
      assert card_line(ctx).text =~ "Rejected by"
      refute card_line(ctx).text =~ "blurred"
    end

    test "words that answer nothing of the bot's are not taken for them", ctx do
      asks!(ctx, ask(ctx))
      press!(ctx, "Reject")
      say(ctx.chat, "What do you mean?")
      drain()
      assert card(ctx).state == :open
    end

    test "a question of one field is answered with words that its form checks", ctx do
      asks!(
        ctx,
        question(ctx, %{"type" => "integer", "label" => "How many?", "required" => true})
      )

      assert ["Answer", "Reject" | _link] = labels(card_line(ctx))
      press!(ctx, "Answer")
      assert said(ctx) =~ "How many?"

      {:ok, bot} = World.bot(ctx.chat.token)
      %{id: asked} = List.last(bot.rooms[room().id].lines)
      say(ctx.chat, "many", reply_to: asked)
      drain()
      assert card(ctx).state == :open

      say(ctx.chat, "12", reply_to: asked)
      drain()
      assert %{state: :answered, answer: %{"answer" => %{"size" => 12}}} = card(ctx)
      assert said(ctx) == "Your answer is taken."
    end

    test "a question of one choice has a button for each", ctx do
      options = [%{"value" => "s", "label" => "Small"}, %{"value" => "l", "label" => "Large"}]
      asks!(ctx, question(ctx, %{"type" => "select", "label" => "Size", "options" => options}))
      assert ["Small", "Large", "Reject" | _link] = labels(card_line(ctx))
      assert card_line(ctx).text =~ "After an answer: no other step runs."
      press!(ctx, "Large")
      assert %{state: :answered, answer: %{"answer" => %{"size" => "l"}}} = card(ctx)
    end

    test "a question of two fields is the admin's alone", ctx do
      fields =
        for name <- ["one", "two"], do: %{"name" => name, "type" => "string", "label" => name}

      asks!(ctx, ask(ctx, %{"form" => %{"fields" => fields}}, "question"))
      assert labels(card_line(ctx)) -- ["Open it in the admin"] == []
      assert card_line(ctx).text =~ "in the admin only"
    end
  end

  describe "in a room where others read" do
    setup ctx do
      {:ok, bot} = World.bot(ctx.chat.token)
      say(ctx.chat, "@#{bot.name} hello", in: group())
      if ctx.chat.account.platform != "practice", do: a_second_later!()
      drain()
      room = Enum.find(rooms(ctx.chat), &(&1.kind == :group))
      {:ok, _room} = Scope.update(room, :arrange, %{cards?: true}, ctx.admin)
      off = Notify.user_setting_key(Settings.chat_pref())
      {:ok, false} = CoreSettings.put_user(off, false, ctx.admin.id)
      :ok
    end

    defp asked_in_the_room!(ctx) do
      asks!(ctx, ask(ctx))
      press!(ctx, "Reject", in: group())
      {_who, asked} = ctx.chat |> lines(in: group()) |> List.last()
      assert asked =~ "Why?"
      assert asked =~ "This is for Lena Fischer."
      asked
    end

    test "only the person who pressed is heard, in answer to the question", ctx do
      refute asked_in_the_room!(ctx) =~ "Answer in this thread"
      write!(ctx, "I say why", in: group(), as: @omar)
      assert card(ctx).state == :open
      write!(ctx, "Too dark", in: group())
      assert %{state: :answered, answer: %{"note" => "Too dark"}} = card(ctx)
    end

    @tag plays: "slack"
    test "in Slack it is the thread, with the bot's name", ctx do
      assert asked_in_the_room!(ctx) =~ "Answer in this thread, and name me first"
      {:ok, bot} = World.bot(ctx.chat.token)
      write!(ctx, "@#{bot.name} Too dark", in: group())
      assert %{state: :answered, answer: %{"note" => "Too dark"}} = card(ctx)
    end
  end

  test "a card that is there already is not put again: one line says why it is heard of", ctx do
    other =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

    asked = %{"answered_by" => ["user:" <> ctx.admin.id, "user:" <> other.id]}
    asks!(ctx, ask(ctx, asked))
    {:ok, given} = Scope.update(card(ctx), :give, %{to_id: ctx.admin.id}, other)
    a_second_later!()
    assert said(ctx) == "This card was given to you."

    at_noon = %{now: ~U[2026-12-02 12:00:00Z], private: %{ash_oban?: true}}
    as_oban = [tenant: ctx.site.id, authorize?: false, context: at_noon]
    reminded = given |> Ash.Changeset.for_update(:remind, %{}, as_oban) |> Ash.update!()
    a_second_later!()
    assert said(ctx) == "This card still waits for you."

    # One person hears one reminder in that time, in a chat as at the bell.
    reminded |> Ash.Changeset.for_update(:remind, %{}, as_oban) |> Ash.update!()
    a_second_later!()
    told = for {_who, text} <- lines(ctx.chat), do: text
    assert Enum.count(told, &(&1 =~ "still waits for you")) == 1
    assert Enum.count(told, &(&1 =~ "The mug")) == 1
  end

  describe "a card that is not what it was" do
    test "a late press is told who answered, and changes nothing", ctx do
      asks!(ctx, ask(ctx))
      %{id: id, buttons: [approve | _more]} = card_line(ctx)
      refused = %{"answer" => "rejected", "note" => "Not yet"}
      {:ok, _done} = MishkaAutomation.answer_wait(card(ctx), refused, opts(ctx))
      drain()
      a_second_later!()
      assert card_line(ctx).buttons == []

      World.press(ctx.chat.token, room(), person(), id, approve["action"])
      drain()
      a_second_later!()
      assert said(ctx) =~ "It does not wait any more. Rejected by"
      assert card(ctx).answer["answer"] == "rejected"
      assert card(ctx).answered_in == nil
    end

    test "one that asks something else is written anew, and its old button answers nothing",
         ctx do
      asks!(ctx, ask(ctx))
      %{id: id, buttons: [approve | _more]} = card_line(ctx)
      card = card(ctx)

      changed =
        card
        |> Ecto.Changeset.change(decision: Map.put(card.decision, "body", "Red mugs"))
        |> MishkaAutomation.Repo.update!()

      World.press(ctx.chat.token, room(), person(), id, approve["action"])
      drain()
      a_second_later!()
      assert card(ctx).state == :open
      assert said(ctx) =~ "This card changed"
      assert card_line(ctx).text =~ "Red mugs"

      World.press(ctx.chat.token, room(), person(), id, approve["action"])
      drain()
      a_second_later!()
      assert said(ctx) =~ "does not work any more"
      assert card(ctx).state == :open

      :ok = MishkaAutomation.Channels.Cards.changed(changed)
      press!(ctx, "Approve")
      assert card(ctx).state == :answered
    end
  end

  test "a chat that is not theirs any more is told nothing of what the card says now", ctx do
    asks!(ctx, ask(ctx))
    %{id: id} = card_line(ctx)
    [identity] = Ash.read!(ChannelIdentity, tenant: ctx.site.id, authorize?: false, page: false)
    :ok = Scope.destroy(identity, :unlink, ctx.admin)
    {:ok, _done} = MishkaAutomation.answer_wait(card(ctx), %{"answer" => "approved"}, opts(ctx))
    drain()
    a_second_later!()
    {:ok, bot} = World.bot(ctx.chat.token)
    line = Enum.find(bot.rooms[room().id].lines, &(&1.id == id))
    assert line.text == "This card is in the admin alone now."
    assert line.buttons == []
  end

  describe "each platform's own way" do
    @tag plays: "telegram"
    test "Telegram: the reply to the question", ctx do
      asks!(ctx, ask(ctx))
      press!(ctx, "Reject")
      assert said(ctx) =~ "Why?"
      write!(ctx, "Too dark")

      assert %{state: :answered, answer: %{"note" => "Too dark"}, answered_in: "telegram"} =
               card(ctx)
    end

    @tag plays: "slack"
    test "Slack: the thread of the card", ctx do
      asks!(ctx, ask(ctx))
      press!(ctx, "Reject")
      assert said(ctx) =~ "Why?"
      write!(ctx, "Too dark")

      assert %{state: :answered, answer: %{"note" => "Too dark"}, answered_in: "slack"} =
               card(ctx)
    end

    @tag plays: "discord"
    test "Discord: its form", ctx do
      asks!(ctx, ask(ctx))
      200 = press_button(ctx.chat, "Reject")
      drain()
      assert card(ctx).state == :open

      assert {:ok, %{form: %{label: "Why? The workflow learns from it"}}} =
               World.bot(ctx.chat.token)

      200 = fill_form(ctx.chat, "Too dark")
      drain()

      assert %{state: :answered, answer: %{"note" => "Too dark"}, answered_in: "discord"} =
               card(ctx)
    end
  end

  defp own(id), do: %{id: "p" <> id, name: "Own", kind: :direct}
end
