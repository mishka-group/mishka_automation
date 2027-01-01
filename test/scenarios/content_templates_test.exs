# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.ContentTemplatesTest do
  @moduledoc """
  The gallery's templates for the blog and the documentation (#34) as a site uses them, each made
  from the gallery with its answers, published and run by the real engine against the stand-in
  provider and a stand-in of the extension (`MishkaAutomation.Test.Ready`):

    * "Comment moderation" approves or marks a comment as spam once its person said yes on a card
      that shows it, and only tells them of one that needs a person, is unsure or was refused;
    * "Share a published post" sends the message through the site's channel after one approval;
    * "Weekly newsletter draft" writes from the posts since the last issue it sent and sends what was
      approved, with changes asked for in between; a week with no post asks no model;
    * "Refresh an old post" takes the post nobody changed for the longest and changes it only once
      approved, and does not offer it again after a no;
    * "Translate new docs pages" leaves a page draft in the other language and tells the reviewer.
  """
  # The extensions' stand-ins, the provider and the net's stub are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Ready
  import MishkaAutomation.Test.UrlToDraft, only: [answer!: 3, asked: 1, card!: 2, changes: 1]
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.AI.Template.TranslateDocs
  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Template
  alias MishkaAutomation.Template.OtherLanguage
  alias MishkaAutomation.Test.{BlogDesk, DocumentDesk}
  alias MishkaAutomation.Tools

  require Ash.Query

  setup :set_req_test_to_shared

  @approved %{"answer" => "approved"}

  describe "comment moderation" do
    setup do
      BlogDesk.install!()
      site!(["admin:dashboard:blog:post"])
    end

    defp sorted!(ctx, content, label, workflow \\ nil) do
      comment = BlogDesk.comment!(ctx.site.id, content)

      if label == :refused,
        do: refuses!(ctx),
        else: answers!(ctx, %{"label" => label, "why" => "Because.", "confidence" => 90})

      input = %{
        "id" => comment.id,
        "guest_name" => "Ana",
        "content" => content,
        "status" => "pending"
      }

      {comment, run!(ctx, workflow || made!(ctx, "moderate_comments"), input)}
    end

    test "a fine comment is shown once its person says yes on a card that holds it", ctx do
      {comment, run} = sorted!(ctx, "Is there a blue one too?", "fine")

      card = card!(ctx, run)
      assert unmarked(card.decision["body"]) =~ "About: Is there a blue one too? (Because.)"
      assert BlogDesk.comment(comment).status == :pending

      assert answer!(ctx, run, @approved).state == :succeeded
      assert BlogDesk.comment(comment).status == :approved

      {asked, system} = asked(ctx)
      assert asked =~ ~r/<<<comment-[0-9a-f]{24}\nName: Ana\nIs there a blue one too\?\ncomment-/
      assert system =~ "- spam: Advertising"
    end

    test "spam is marked, and a no leaves it waiting", ctx do
      workflow = made!(ctx, "moderate_comments")
      {comment, run} = sorted!(ctx, "Cheap pills at http://pills.example", "spam", workflow)
      assert answer!(ctx, run, @approved).state == :succeeded
      assert BlogDesk.comment(comment).status == :spam

      {comment, run} = sorted!(ctx, "Cheap mugs", "spam", workflow)
      answer!(ctx, run, %{"answer" => "rejected", "note" => "It is a customer."})
      assert BlogDesk.comment(comment).status == :pending
    end

    test "one for a person, an unsure one and a refused one change nothing and tell them", ctx do
      workflow = made!(ctx, "moderate_comments")

      for label <- ["person", "unsure", :refused] do
        {comment, run} = sorted!(ctx, "You owe me an answer.", label, workflow)
        assert run.state == :succeeded
        assert card!(ctx, run) == nil
        assert output(run, "notify")["text"] =~ ~r/^You owe me an answer\./
        assert BlogDesk.comment(comment).status == :pending
      end
    end
  end

  describe "sharing a published post" do
    setup do
      BlogDesk.install!()
      ctx = site!(["admin:dashboard:blog:post"])
      connection!(ctx, "The team chat")

      channel =
        [name: "News", connection: "The team chat", actor: ctx.admin, tenant: ctx.site.id]
        |> Generator.channel()
        |> Generator.generate()

      answers = %{
        "channel" => MishkaAutomation.Channel.key(channel),
        "posts_at" => "https://example.com/blog/"
      }

      Map.put(ctx, :answers, answers)
    end

    @post %{"post" => %{"title" => ~s(The "blue" mug is back), "slug" => "blue-mug"}}

    test "one approval sends its title and its link to the channel", ctx do
      test = self()

      stub_net(fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test, {:sent, conn.request_path, JSON.decode!(body)})
        Plug.Conn.send_resp(conn, 200, "ok")
      end)

      run = run!(ctx, made!(ctx, "share_post", ctx.answers, :as_made), @post)
      text = ~s(The "blue" mug is back\n\nhttps://example.com/blog/blue-mug)
      assert card!(ctx, run).decision["body"] == text
      refute_received {:sent, _path, _body}

      assert answer!(ctx, run, @approved).state == :succeeded
      assert_received {:sent, "/messages", %{"text" => ^text}}
    end

    test "on Mastodon it is one post of the account, with a key that posts it once", ctx do
      test = self()

      stub_net(fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        key = Plug.Conn.get_req_header(conn, "idempotency-key")
        send(test, {:sent, conn.request_path, JSON.decode!(body), key})
        Req.Test.json(conn, %{"id" => "1"})
      end)

      connection!(ctx, "Mastodon")
      answers = %{"posts_at" => "https://example.com/blog/", "visibility" => "unlisted"}
      run = run!(ctx, made!(ctx, "share_mastodon", answers, 4), @post)
      assert answer!(ctx, run, @approved).state == :succeeded

      text = ~s(The "blue" mug is back\n\nhttps://example.com/blog/blue-mug)
      said = %{"status" => text, "visibility" => "unlisted"}
      assert_received {:sent, "/api/v1/statuses", ^said, [_key]}
    end

    test "a no sends nothing", ctx do
      stub_net(fn _conn -> flunk("a message was sent") end)
      run = run!(ctx, made!(ctx, "share_post", ctx.answers, 4), @post)
      assert answer!(ctx, run, %{"answer" => "rejected", "note" => "No."}).state == :cancelled
    end

    test "it asks for a channel, and for an address that is one", ctx do
      for {answer, said} <- [
            {%{"channel" => ""}, "channel: This is needed."},
            {%{"posts_at" => "my blog"}, "http"}
          ] do
        assert {:error, error} =
                 MishkaAutomation.create_from_template(
                   "share_post",
                   %{answers: Map.merge(ctx.answers, answer)},
                   opts(ctx)
                 )

        assert error |> Exception.message() |> unmarked() =~ said
      end
    end
  end

  describe "the weekly newsletter" do
    setup do
      BlogDesk.install!()
      site!(["admin:dashboard:blog:post"])
    end

    @since %{"since" => "2026-12-14T09:00:00Z"}

    defp posts!(ctx) do
      for {title, day} <- [{"Old news", 1}, {"Blue mugs", 15}, {"Winter hours", 18}] do
        BlogDesk.post!(ctx.site.id, %{
          title: title,
          excerpt: "About #{title}.",
          published_at: DateTime.new!(Date.new!(2026, 12, day), ~T[10:00:00])
        })
      end
    end

    test "is written from the posts since the last run, changed once and sent", ctx do
      posts!(ctx)
      answers!(ctx, %{"subject" => "Mugs and hours", "text" => "Two news this week."})

      workflow = made!(ctx, "newsletter_draft", %{"to" => "list@example.org"}, :as_made)
      run = run!(ctx, workflow, @since)
      {wrote, _system} = asked(ctx)

      assert wrote =~
               "Title: Winter hours\nLink: https://example.com/blog/winter-hours\n" <>
                 "About: About Winter hours.\n\nTitle: Blue mugs"

      refute wrote =~ "Old news"

      card = card!(ctx, run)

      assert {card.title, card.decision["look"]["text"]} ==
               {"Mugs and hours", "Two news this week."}

      answers!(ctx, %{"subject" => "Mugs and hours", "text" => "Two short news."})
      run = answer!(ctx, run, changes("Shorter."))
      {again, _system} = asked(ctx)
      assert again =~ "when this is the first one): Shorter."
      assert again =~ "text: Two news this week."

      run = answer!(ctx, run, @approved)
      assert run.state == :succeeded

      assert %{"to" => "list@example.org", "subject" => "Mugs and hours"} = output(run, "send")
    end

    test "tells no post twice: a run goes on from the last issue that was sent", ctx do
      posts!(ctx)
      workflow = made!(ctx, "newsletter_draft", %{"to" => "list@example.org"}, 4)
      issue = %{"subject" => "Mugs", "text" => "Two news."}

      # Turned down: its posts are still news, whether by hand or on the schedule.
      answers!(ctx, issue)
      run = run!(ctx, workflow, @since)
      assert answer!(ctx, run, %{"answer" => "rejected", "note" => "No."}).state == :cancelled
      asked(ctx)

      # Waits for its answer: not sent yet either.
      answers!(ctx, issue)
      waits = run!(ctx, workflow)
      {wrote, _system} = asked(ctx)
      assert wrote =~ "Title: Blue mugs"
      refute wrote =~ "Old news"

      # It read an hour ago; a post came half an hour later, while its card waited.
      now = DateTime.utc_now()

      read =
        MishkaAutomation.StepRun
        |> Ash.Query.filter(run_id == ^waits.id and step_id == "read")
        |> Ash.read_one!(opts(ctx))

      Ash.Seed.update!(read, %{finished_at: DateTime.add(now, -60, :minute)}, tenant: ctx.site.id)

      BlogDesk.post!(ctx.site.id, %{
        title: "Gift cards",
        excerpt: "New.",
        published_at: DateTime.add(now, -30, :minute)
      })

      assert answer!(ctx, waits, @approved).state == :succeeded

      # That post is in the next one, the sent ones are not.
      answers!(ctx, issue)
      run = run!(ctx, workflow, @since)
      {wrote, _system} = asked(ctx)
      assert wrote =~ "Title: Gift cards"
      refute wrote =~ "Blue mugs"
      assert answer!(ctx, run, @approved).state == :succeeded

      for input <- [%{}, @since] do
        run = run!(ctx, workflow, input)
        assert run.state == :succeeded
        assert line(run, "no_posts") =~ "no post was published since the last issue"
      end

      refute_received {:ai_stand_in, _port, _seen}
    end

    test "a try in the sandbox moves nothing", ctx do
      posts!(ctx)
      workflow = made!(ctx, "newsletter_draft", %{}, 4)
      start_run!(%{workflow_id: workflow.id, sandbox: true, input: @since}, opts(ctx))
      drain()

      answers!(ctx, %{"subject" => "Mugs", "text" => "Two news."})
      run!(ctx, workflow, @since)
      {wrote, _system} = asked(ctx)
      assert wrote =~ "Title: Blue mugs"
    end

    test "with no new post says so and asks no model", ctx do
      run = run!(ctx, made!(ctx, "newsletter_draft"), @since)
      assert run.state == :succeeded
      assert line(run, "no_posts") =~ "no post was published since the last issue"
      refute_received {:ai_stand_in, _port, _seen}
    end

    test "a model that refuses ends on a line that says why", ctx do
      posts!(ctx)
      refuses!(ctx)
      run = run!(ctx, made!(ctx, "newsletter_draft"), @since)
      assert run.state == :succeeded
      assert line(run, "say_nothing") =~ "No newsletter was written: The model"
    end
  end

  describe "refreshing an old post" do
    setup do
      BlogDesk.install!()
      ctx = site!(["admin:dashboard:blog:post"])
      long_ago = DateTime.add(DateTime.utc_now(), -800, :day)

      for {title, days} <- [{"Our first mug", 800}, {"Our second mug", 500}, {"New", 3}] do
        BlogDesk.post!(ctx.site.id, %{
          title: title,
          content: "<p>#{title} costs 9 euros.</p>",
          published_at: DateTime.truncate(long_ago, :second),
          updated_at: DateTime.add(DateTime.utc_now(), -days, :day)
        })
      end

      ctx
    end

    @new "<p>Our first mug is small and blue.</p>"

    defp written!(ctx),
      do:
        answers!(ctx, %{
          "text" => @new,
          "what_changed" => "A shorter first line.",
          "facts_to_check" => "The price, 9 euros."
        })

    defp content(ctx, title),
      do: ctx.site.id |> BlogDesk.posts() |> Enum.find(&(&1.title == title)) |> Map.get(:content)

    test "takes the one nobody changed for the longest, and changes it once approved", ctx do
      written!(ctx)
      run = run!(ctx, made!(ctx, "refresh_post"))

      {wrote, _system} = asked(ctx)
      assert wrote =~ "Title: Our first mug\n\n<p>Our first mug costs 9 euros.</p>"

      card = card!(ctx, run)
      body = unmarked(card.decision["body"])
      assert body =~ "About: Our first mug What it changed: A shorter first line."
      assert body =~ "What you should check: The price, 9 euros."

      assert Enum.any?(
               card.decision["look"]["rows"],
               &match?(%{"name" => "Content", "value" => @new}, &1)
             )

      assert content(ctx, "Our first mug") =~ "costs 9 euros"

      assert answer!(ctx, run, @approved).state == :succeeded
      assert content(ctx, "Our first mug") == @new
      assert content(ctx, "Our second mug") =~ "costs 9 euros"
    end

    test "a no leaves the post as it is", ctx do
      written!(ctx)
      run = run!(ctx, made!(ctx, "refresh_post"))
      answer!(ctx, run, %{"answer" => "rejected", "note" => "No."})
      assert content(ctx, "Our first mug") =~ "costs 9 euros"
    end

    test "a post somebody said no to is not offered again by the same workflow", ctx do
      workflow = made!(ctx, "refresh_post")

      say_no! = fn workflow, note ->
        written!(ctx)
        run = run!(ctx, workflow)
        {wrote, _system} = asked(ctx)
        answer!(ctx, run, %{"answer" => "rejected", "note" => note})
        wrote
      end

      assert say_no!.(workflow, "Not this one.") =~ "Title: Our first mug"
      assert say_no!.(workflow, "Nor this one.") =~ "Title: Our second mug"

      run = run!(ctx, workflow)
      assert run.state == :succeeded
      assert unmarked(line(run, "no_post")) =~ "or somebody said no to it"
      refute_received {:ai_stand_in, _port, _seen}

      assert say_no!.(made!(ctx, "refresh_post"), "No.") =~ "Title: Our first mug"
    end

    test "with no post old enough says so and asks no model", ctx do
      run = run!(ctx, made!(ctx, "refresh_post", %{"days" => 1000}))
      assert run.state == :succeeded
      assert line(run, "no_post") =~ "1000"
      refute_received {:ai_stand_in, _port, _seen}
    end
  end

  describe "translating a new docs page" do
    setup do
      DocumentDesk.install!()
      site!(["admin:dashboard:document:section"])
    end

    @page %{
      "id" => "0199d0c0-0000-7000-8000-000000000001",
      "workspace_version_id" => "0199d0c0-0000-7000-8000-000000000002",
      "language_group_id" => "0199d0c0-0000-7000-8000-000000000003",
      "title" => "Install it",
      "slug" => "install-it",
      "content" => "<p>Start the server with <code>mix phx.server</code>.</p>",
      "language" => "en",
      "change_version" => "1.2.0"
    }

    test "leaves a draft in the other language, tied to its page, and tells the reviewer", ctx do
      answers!(ctx, %{"title" => "Installieren"})
      german = "<p>Starte den Server mit <code>mix phx.server</code>.</p>"
      answers!(ctx, german)

      workflow = made!(ctx, "translate_docs")

      assert [%{"settings" => %{"only_when" => ~s(language is "en")}}] =
               workflow.draft["triggers"]

      run = run!(ctx, workflow, @page)
      assert run.state == :succeeded

      assert [draft] = DocumentDesk.drafts(ctx.site.id)
      assert {draft.title, draft.content, draft.language} == {"Installieren", german, "de"}
      assert {draft.slug, draft.change_version} == {"install-it", "1.2.0"}
      assert draft.version_increment_type == :none
      assert draft.language_group_id == @page["language_group_id"]
      assert output(run, "notify")["text"] =~ "Installieren (de)"
    end

    test "a page with no text asks no model, and a refusal leaves no draft", ctx do
      workflow = made!(ctx, "translate_docs")
      run = run!(ctx, workflow, %{@page | "content" => nil})
      assert line(run, "no_text") == "The page has no text to translate: Install it"
      refute_received {:ai_stand_in, _port, _seen}

      answers!(ctx, %{"title" => "Installieren"})
      refuses!(ctx)
      run = run!(ctx, workflow, @page)
      assert line(run, "say_nothing") =~ "The page was not translated: The model"
      assert DocumentDesk.drafts(ctx.site.id) == []
    end

    test "on a site that asks before a draft is saved, a no is said and leaves none", ctx do
      saves = Tools.of("document:section_draft:create", ctx.site.id)
      {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, saves, :ask)

      answers!(ctx, %{"title" => "Installieren"})
      answers!(ctx, "<p>Starte den Server.</p>")
      run = run!(ctx, made!(ctx, "translate_docs"), @page)

      run = answer!(ctx, run, %{"answer" => "rejected", "note" => "We translate it ourselves."})
      assert run.state == :succeeded
      assert line(run, "say_nothing") =~ "The page was not translated: We translate it ourselves."
      assert DocumentDesk.drafts(ctx.site.id) == []
    end

    test "offers the languages of the site and no other, and says where one is added", ctx do
      offered = fn ->
        context = %{site_id: ctx.site.id, actor: ctx.admin}

        for key <- TranslateDocs.setup_keys(context),
            key[:name] in [:from, :language],
            into: %{},
            do: {key[:name], Enum.map(key[:options], &elem(&1, 1))}
      end

      missing = fn ->
        {:ok, entry} = Template.fetch("translate_docs", %{site_id: ctx.site.id})

        for %{connected?: false, kind: :setup} = need <-
              Template.needs(entry, ctx.site.id, ctx.admin),
            need[:check] == OtherLanguage,
            do: need.help
      end

      {:ok, _} = MishkaCmsCore.Settings.put("site.languages", ["fr"], site_id: ctx.site.id)
      assert offered.() == %{from: ["fr"], language: []}
      assert missing.() == ["An admin adds one in the CMS settings, General, Languages"]

      {:ok, _} = MishkaCmsCore.Settings.put("site.languages", ["fr", "ar"], site_id: ctx.site.id)
      assert offered.() == %{from: ["fr", "ar"], language: ["fr", "ar"]}
      assert missing.() == []
    end

    test "the two languages must differ", ctx do
      assert {:error, error} =
               MishkaAutomation.create_from_template(
                 "translate_docs",
                 %{answers: %{"language" => "en"}},
                 opts(ctx)
               )

      assert Exception.message(error) =~ "Pick another language"
    end
  end
end
