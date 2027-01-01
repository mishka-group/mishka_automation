# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.ReadyRecordedTest do
  @moduledoc """
  The gallery's templates (#34) on a real model's answers (`deepseek-v4.1-flash` at OpenCode Go),
  each on a short and a long input of a made-up shop: what it hands a person has the shape its
  prompt asks for, holds the facts it was given and adds none. The answers are recorded;
  `mix mishka_automation.ai.record` asks for them again.
  """
  # Recording runs share one budget of real calls; the extensions and the net's stub are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Ready
  import MishkaAutomation.Test.UrlToDraft, only: [answer!: 3, card!: 2]
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.Test.{AI, AIStandIn, BlogDesk, DocumentDesk}

  @host "http://93.184.215.14"

  setup_all do
    if AI.recording?(), do: AIStandIn.real_budget(0.05)
    :ok
  end

  setup :set_req_test_to_shared

  # A line for a person: whole sentences, not "yes", a key word or an empty text.
  defp sentences?(text), do: text =~ ~r/^[\p{Lu}`].*\p{L}+ .*\p{L}+ .*\p{L}+.*[.!?]\s*$/us

  # A text sent as it is, with no mark of Markdown or HTML and no fence.
  defp plain?(text), do: not (text =~ ~r/\*\*|\]\(|^#|```|<\/?[a-z]/m)

  defp blog!(call) do
    BlogDesk.install!()
    site!(["admin:dashboard:blog:post"], [call])
  end

  describe "comment moderation" do
    for {size, call, label, status, content} <- [
          {"a short question", "ready_comment", "fine", :approved,
           "Lovely lamp! Does the green one come with the longer cable too?"},
          {"a long advertisement", "ready_comment_long", "spam", :spam,
           """
           Hello dear readers, what a wonderful blog, I always read it. I want to tell you about our
           shop for watches. We have more than 4000 watches of every brand, for men and for women,
           all at 80 percent off and only this week. Free delivery to every country. Visit
           https://watches.example/sale and https://watches.example/new today, use the code BLOG10
           and tell your friends. We also buy old gold and we offer cheap loans to everybody, see
           https://loans.example. Best prices, best watches, cheap watches, buy watches online.
           """}
        ] do
      @tag call: call
      test "#{size}: #{label}" do
        ctx = blog!(unquote(call))
        comment = BlogDesk.comment!(ctx.site.id, unquote(content))

        input = %{
          "id" => comment.id,
          "guest_name" => "Ana",
          "content" => unquote(content),
          "status" => "pending"
        }

        run = run!(ctx, made!(ctx, "moderate_comments"), input)
        assert output(run, "sort")["label"] == unquote(label)
        assert sentences?(output(run, "sort")["why"])
        assert answer!(ctx, run, %{"answer" => "approved"}).state == :succeeded
        assert BlogDesk.comment(comment).status == unquote(status)
      end
    end
  end

  describe "the newsletter" do
    defp newsletter!(call, posts) do
      ctx = blog!(call)

      for {{title, slug, about}, hours} <- Enum.with_index(posts) do
        BlogDesk.post!(ctx.site.id, %{
          title: title,
          slug: slug,
          excerpt: about,
          published_at: DateTime.add(~U[2026-12-15 09:00:00Z], hours, :hour)
        })
      end

      run = run!(ctx, made!(ctx, "newsletter_draft"), %{"since" => "2026-12-14T09:00:00Z"})
      card = card!(ctx, run)
      text = card.decision["look"]["text"]

      for {title, slug, _about} <- posts do
        # A single post's title is the subject, which the text does not say again.
        assert card.title <> "\n" <> text =~ ~r/^#{Regex.escape(title)}$/m
        assert text =~ ~r/^#{Regex.escape("https://example.com/blog/" <> slug)}$/m
      end

      assert length(Regex.scan(~r/https?:/, text)) == length(posts)
      assert plain?(text)
      assert String.length(card.title) <= 80
      {card.title, text}
    end

    test "of six posts tells the news itself and names each with its link" do
      {_subject, text} =
        newsletter!("ready_newsletter", [
          {"How we pack glass", "how-we-pack-glass",
           "Paper instead of foam: what we tried over a year, what broke, and why we now fold the box twice."},
          {"The Fjord lamp now comes in green", "fjord-green",
           "From 4 May the Fjord desk lamp is sold in moss green, next to white and black. The price stays at 79 euros and the cable is half a metre longer."},
          {"Meet Lena, who repairs your lamps", "meet-lena",
           "Lena has repaired lamps for twelve years. She tells which parts she can still get and which three faults she sees every week."},
          {"Our shop is closed on 24 December", "closed-24-december",
           "The shop and the phone rest on 24, 25 and 26 December. Orders of those days leave on the 27th."},
          {"Descale a kettle in half an hour", "descale-a-kettle",
           "Two spoons of citric acid, half a litre of water and thirty minutes."},
          {"Three lamps for a small desk", "small-desk-lamps",
           "A clamp, a wall arm and a narrow foot: which one leaves room for your elbows."}
        ])

      refute text =~ ~r/this (issue|post|newsletter)|read this/i
      assert text =~ "79"

      assert text |> String.split("\n") |> hd() =~
               ~r/^(How we|The Fjord|Meet Lena|Our shop|Descale a|Three lamps)/,
             "a title is its first line"
    end

    test "of one German post is short and German" do
      {subject, text} =
        newsletter!("ready_newsletter_short", [
          {"Unser Laden ist am 24. Dezember geschlossen", "geschlossen",
           "Am 24., 25. und 26. Dezember ruhen Laden und Telefon. Bestellungen gehen am 27. raus."}
        ])

      assert subject =~ ~r/geschlossen|Dezember|Laden/
      assert text =~ "27."
      refute text =~ ~r/\b(the|and|our)\b/i
      assert length(String.split(text, "24., 25.")) == 2, "it says its one post once"
    end
  end

  describe "refreshing an old post" do
    defp refreshed!(call, title, content) do
      ctx = blog!(call)
      old = ~U[2023-03-01 09:00:00Z]
      times = %{published_at: old, updated_at: old}
      BlogDesk.post!(ctx.site.id, Map.merge(times, %{title: title, content: content}))

      run = run!(ctx, made!(ctx, "refresh_post"))
      written = output(run, "write")
      assert sentences?(written["what_changed"])
      assert sentences?(written["facts_to_check"])
      assert String.starts_with?(written["text"], "<p")
      refute written["text"] =~ "```"
      assert card!(ctx, run).decision["body"] =~ "What you should check: "
      written
    end

    test "of a short text keeps its facts, loses its padding and names the price to check" do
      written =
        refreshed!("ready_refresh", "How to descale a kettle", """
        <p>In this article we would like to take the opportunity to talk a little bit about the topic of
        descaling, which is a topic that a lot of our customers ask us about on a very regular basis.</p>
        <p>If your kettle has a white layer in it then this is lime. Lime comes from hard water. It is not
        dangerous but it makes the kettle slower. What you can do is you take 2 spoons of citric acid and
        you put it in half a litre of water in the kettle and you wait 30 minutes, do not boil it. After
        that rinse it two times. We sell citric acid for 3.50 euros in our shop in the Main Street.</p>
        <p>See also <a href="https://example.com/care">our care page</a>.</p>
        """)

      for fact <- ["citric acid", "30 minutes", "3.50", ~s(href="https://example.com/care")],
          do: assert(written["text"] =~ fact)

      refute written["text"] =~ "take the opportunity"
      assert written["facts_to_check"] =~ "3.50"
    end

    test "of a long one keeps its picture, its links, its numbers and its headings" do
      written =
        refreshed!("ready_refresh_long", "Choosing a desk lamp in 2022", """
        <p>A lot of people come into our shop and they ask for a desk lamp and then when we ask them what
        for they do not really know, so we thought that it would be a good idea to write down the things
        that we always ask and that you can think about at home before you come.</p>
        <h2>Light</h2>
        <p>The first thing is the light. For reading you want about 500 lux on the page. A bulb with 470
        lumen at 40 cm gives you that. For drawing you want more, we say 800 lumen. The colour of the light
        is written in kelvin on the box, 2700 is warm and 4000 is neutral, and for a desk most of our
        customers like 3000 and in the evening they like it warmer, which is why the Fjord has a switch.</p>
        <p><img src="/media/fjord-on-desk.jpg" alt="The Fjord lamp on a small desk"></p>
        <h2>The arm</h2>
        <p>If you write with the right hand then the lamp should be on the left because otherwise the hand
        makes a shadow on what you write, and if you write with the left hand then it is the other way
        around. A long arm is good for a deep desk. A clamp is good when there is no room for a foot. The
        clamp of the Fjord fits on a table top up to 6 cm.</p>
        <h2>What it costs</h2>
        <p>The Fjord costs 79 euros and the Skerry costs 49 euros. The bulbs are 6 euros and they are in
        our shop and at <a href="https://example.com/shop/bulbs">our bulbs page</a>. Since 1 September 2021
        the box shows the new energy label from A to G, both our lamps are sold with a bulb of class E.</p>
        <h2>Repair</h2>
        <p>Both lamps can be opened with a normal screwdriver and we have the parts for at least 10 years.
        Bring it in, or read <a href="https://example.com/repair">how our repair works</a>.</p>
        """)

      for kept <- [
            ~s(src="/media/fjord-on-desk.jpg"),
            ~s(href="https://example.com/shop/bulbs"),
            ~s(href="https://example.com/repair"),
            "470",
            "3000",
            "6 cm",
            "79",
            "49",
            "10 years"
          ],
          do: assert(written["text"] =~ kept)

      assert length(Regex.scan(~r/<h2/, written["text"])) >= 3
      assert written["facts_to_check"] =~ ~r/79.*49/s
      assert length(Regex.scan(~r/out of date/, written["facts_to_check"])) <= 1
    end
  end

  describe "translating a docs page" do
    defp translated!(calls, content) do
      DocumentDesk.install!()
      ctx = site!(["admin:dashboard:document:section"], calls)

      run =
        run!(ctx, made!(ctx, "translate_docs"), %{
          "id" => "0199d0c0-0000-7000-8000-000000000001",
          "workspace_version_id" => "0199d0c0-0000-7000-8000-000000000002",
          "title" => "Install the server",
          "slug" => "install",
          "language" => "en",
          "change_version" => "1.2.0",
          "content" => content
        })

      assert run.state == :succeeded
      assert [draft] = DocumentDesk.drafts(ctx.site.id)
      assert draft.title == "Den Server installieren"
      refute draft.content =~ "```"

      # Every tag, in its order, and every address and line of code as they were.
      tags = &Regex.scan(~r/<[^>]+>/, &1)
      code = &Regex.scan(~r/<code.*?<\/code>/s, &1)
      assert tags.(draft.content) == tags.(content)
      assert code.(draft.content) == code.(content)

      refute Regex.replace(~r/<code.*?<\/code>/s, draft.content, "") =~
               ~r/\b(the|and|you|with)\b/i

      draft.content
    end

    test "of a short text keeps its tags and its code" do
      german =
        translated!(["ready_translate_title", "ready_translate"], """
        <h2>Before you begin</h2><p>You need Elixir 1.20 and a database.</p>
        <pre><code class="language-bash">mix deps.get
        mix ecto.setup</code></pre>
        <p>Then open <a href="/guides/start">the first guide</a> and press <strong>Start</strong>.</p>
        """)

      assert german =~ "Datenbank"
      assert german =~ "Elixir 1.20"
    end

    test "of a long one leaves out nothing" do
      german =
        translated!([{:replayed, "ready_translate_title"}, "ready_translate_long"], """
        <p>This page shows how to put the server on a machine of your own. It takes about ten minutes.</p>
        <h2>What you need</h2>
        <ul><li>A machine with 2 GB of memory</li><li>PostgreSQL 18</li><li>A domain name that points to the machine</li></ul>
        <h2>Get the release</h2>
        <p>Download the newest release and unpack it. The folder <code>releases</code> holds one folder for each version.</p>
        <pre><code class="language-bash">curl -LO https://example.com/server.tar.gz
        tar -xzf server.tar.gz # the current folder</code></pre>
        <h2>Set it up</h2>
        <p>The server reads its settings from the environment:</p>
        <table><thead><tr><th>Name</th><th>What it does</th></tr></thead><tbody><tr><td><code>DATABASE_URL</code></td><td>The address of the database.</td></tr><tr><td><code>PORT</code></td><td>The port it listens on, 4000 when it is not set.</td></tr></tbody></table>
        <blockquote><p>Keep the address of the database secret: it holds a password.</p></blockquote>
        <h2>Start it</h2>
        <pre><code class="language-bash">bin/server start</code></pre>
        <p>Open the address in a browser. When the page stays empty, look at <a href="/guides/logs#errors">the logs</a> first.</p>
        """)

      for kept <- ["PostgreSQL 18", "2 GB", "4000"], do: assert(german =~ kept)
    end
  end

  describe "the site's report" do
    defp report!(call, links, bad) do
      ctx = site!([], [call])
      named = ~s(<head><title>x</title><meta name="description" content="x"></head>)
      list = Enum.map(links, &~s(<a href="#{&1}">x</a>))

      stub_net(fn conn ->
        conn = Plug.Conn.put_resp_content_type(conn, "text/html")

        case bad[conn.request_path] do
          nil -> Plug.Conn.send_resp(conn, 200, [named | list])
          :no_title -> Plug.Conn.send_resp(conn, 200, "<head></head>")
          :no_description -> Plug.Conn.send_resp(conn, 200, "<head><title>x</title></head>")
          status -> Plug.Conn.send_resp(conn, status, "")
        end
      end)

      run = run!(ctx, made!(ctx, "site_audit", %{"address" => @host <> "/"}, 4))
      run = answer!(ctx, run, %{"answer" => "approved"})
      assert run.state == :succeeded
      report = output(run, "write")["text"]
      assert plain?(report)
      assert report |> String.split("\n", parts: 2) |> hd() |> sentences?()

      for path <- links,
          named = length(Regex.scan(~r/#{Regex.escape(@host <> path)}(?![\w-])/, report)),
          do: assert({path, named} == {path, if(bad[path], do: 1, else: 0)})

      report
    end

    defp at(report, path), do: report |> :binary.match(@host <> path) |> elem(0)

    test "on a few pages begins with how it is and puts the worst first" do
      bad = %{"/old" => :no_description, "/gone" => 404, "/team" => :no_description}
      report = report!("ready_audit", ~w(/mugs /old /gone /team), bad)
      assert at(report, "/gone") < at(report, "/old")
    end

    test "on many pages names each once, and none that is well" do
      well = for n <- 1..15, do: "/mug-#{n}"

      bad =
        Map.new(~w(/cart /checkout), &{&1, 500})
        |> Map.merge(Map.new(~w(/spring-sale /team/lena /jobs), &{&1, 404}))
        |> Map.merge(Map.new(~w(/imprint /returns), &{&1, :no_title}))
        |> Map.merge(Map.new(~w(/lamps /kettles /plates /bowls /glasses), &{&1, :no_description}))

      report = report!("ready_audit_long", well ++ Map.keys(bad), bad)

      for broken <- ~w(/cart /checkout /spring-sale /jobs),
          bare <- ~w(/imprint /lamps /bowls),
          do: assert(at(report, broken) < at(report, bare))
    end
  end

  describe "tagging a ticket" do
    defp tagged!(call, subject, text) do
      ctx = site!([], [call])
      connection!(ctx, "The help desk")
      test = self()

      stub_net(fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test, {:tags, JSON.decode!(body)["tags"]})
        Req.Test.json(conn, %{})
      end)

      input = %{"id" => "4711", "subject" => subject, "text" => text}
      assert run!(ctx, made!(ctx, "tag_tickets", %{}, 4), input).state == :succeeded
      assert_received {:tags, tags}
      tags
    end

    for {call, topic, subject, text} <- [
          {"ready_ticket_bug", "bug", "Error 500",
           "When I open my orders I get an error 500 and nothing else."},
          {"ready_ticket_question", "question", "The Fjord lamp",
           "Does the Fjord lamp also fit on a table top of 5 cm?"},
          {"ready_ticket_bill", "billing", "Invoice",
           "Can you send me the invoice of order 1182 again?"},
          {"ready_ticket_wish", "feature", "Gift cards",
           "It would be great if I could buy a gift card for a friend in your shop."},
          {"ready_ticket_praise", "praise", "Thank you",
           "The lamp arrived a day early and it is beautiful. Thank you, Lena!"}
        ] do
      test "of one line: #{topic}" do
        assert [unquote(topic), "lang-en", urgency] =
                 tagged!(unquote(call), unquote(subject), unquote(text))

        if unquote(topic) != "bug", do: assert(urgency in ["urgency-low", "urgency-normal"])
        if unquote(topic) == "praise", do: assert(urgency == "urgency-low")
      end
    end

    test "of a long German one finds what it is about" do
      tags =
        tagged!("ready_ticket_long", "Bezahlen geht nicht", """
        Guten Tag,

        ich kaufe seit vier Jahren bei Ihnen und war immer zufrieden. Seit gestern Abend kann ich aber nicht
        mehr bezahlen. Ich lege drei Tassen in den Warenkorb, gehe zur Kasse und gebe meine Adresse ein. Wenn
        ich auf "Jetzt kaufen" drücke, wird die Seite weiß und es passiert nichts mehr. Ich habe es mit Firefox
        und mit Safari versucht, auf dem Rechner und auf dem Telefon, immer das Gleiche. Meine Kollegin hat
        dasselbe Problem mit einer anderen Bestellung.

        Das Geschenk muss am Freitag da sein, deshalb brauche ich heute noch eine Lösung.

        Viele Grüße
        Jana
        """)

      assert tags == ["bug", "lang-de", "urgency-high"]
    end
  end

  describe "the release notes" do
    defp notes!(call, last, messages) do
      ctx = site!([], [call])
      connection!(ctx, "GitHub")
      commits = Enum.map(messages, &%{"commit" => %{"message" => &1}})

      stub_net(fn conn ->
        case {conn.request_path, last} do
          {"/repos/owner/name/releases/latest", nil} ->
            conn |> Plug.Conn.put_status(404) |> Req.Test.json(%{})

          {"/repos/owner/name/releases/latest", tag} ->
            Req.Test.json(conn, %{"tag_name" => tag})

          {"/repos/owner/name/commits", nil} ->
            Req.Test.json(conn, commits)

          _compare ->
            Req.Test.json(conn, %{"commits" => commits})
        end
      end)

      run =
        run!(ctx, made!(ctx, "release_notes", %{"repo" => "owner/name"}, 4), %{
          "ref" => "v2.0.0",
          "ref_type" => "tag"
        })

      card = card!(ctx, run)
      assert card.title =~ "v2.0.0"
      notes = card.decision["look"]["text"]
      assert notes |> String.split("\n", parts: 2) |> hd() |> sentences?()
      notes
    end

    test "of a few commits leave out what no user sees" do
      notes =
        notes!("ready_release", "v1.1.0", [
          "feat: pay later with an invoice (#41)\n\nFor customers with an account.",
          "chore: format the tests",
          "fix: the price of a set was rounded down (#43)",
          "feat!: the old /cart API is gone, use /basket (#44)",
          "chore(deps): bump credo to 1.7.12"
        ])

      for kept <- ["## Breaking changes", "## New", "## Fixed", "/basket", "#41", "#43", "#44"],
          do: assert(notes =~ kept)

      refute notes =~ "credo"
      refute notes =~ "## Other"
    end

    test "of many commits, the first release, put a change's commits in one point" do
      notes =
        notes!("ready_release_long", nil, [
          "feat: a basket that keeps its mugs for 30 days (#3)",
          "test: the basket",
          "feat: gift wrapping for 4 euros (#5)",
          "fix: typo in gift wrapping (#6)",
          "refactor: split the price module",
          "feat: search by colour (#8)",
          "feat: search by size (#9)",
          "ci: cache the build",
          "fix: search found sold out mugs (#11)",
          "docs: how to run the shop on your machine",
          "perf: the front page loads its pictures as you scroll (#13)",
          "chore: update the lock file",
          "feat: orders can be tracked from the email (#14)",
          "fix: the email of an order showed the wrong day (#15)",
          "style: format",
          "chore: release 2.0.0"
        ])

      for kept <- ~w(#3 #5 #8 #9 #13 #14), do: assert(notes =~ ~r/#{kept}\b/)

      for left_out <- ["refactor", "lock file", "cache the build", "Breaking"],
          do: refute(notes =~ left_out)

      assert notes =~ "## New"
      assert Enum.count(String.split(notes, "\n"), &String.starts_with?(&1, "- ")) in 5..10
    end
  end

  describe "the review of a pull request" do
    defp reviewed!(call, diff, pull, answers \\ %{}) do
      ctx = site!([], [call])
      connection!(ctx, "GitHub")
      test = self()

      stub_net(fn
        %{method: "GET"} = conn ->
          Plug.Conn.send_resp(conn, 200, diff)

        conn ->
          {:ok, body, conn} = Plug.Conn.read_body(conn)
          send(test, {:comment, JSON.decode!(body)["body"]})
          conn |> Plug.Conn.put_status(201) |> Req.Test.json(%{"id" => 1})
      end)

      run =
        run!(ctx, made!(ctx, "review_pull", answers, 4), %{
          "action" => "opened",
          "number" => 12,
          "pull_request" => Map.put(pull, "draft", false)
        })

      refute_received {:comment, _before_a_person_read_it}
      run = answer!(ctx, run, %{"answer" => "approved"})
      assert run.state == :succeeded
      assert_received {:comment, review}
      assert review |> String.split("\n", parts: 2) |> hd() |> sentences?()
      assert [_first, points, _tests] = String.split(review, ["**Look at**", "**Tests**"])
      assert review |> String.split() |> length() <= 330
      {review, points}
    end

    @price """
    diff --git a/lib/shop/price.ex b/lib/shop/price.ex
    --- a/lib/shop/price.ex
    +++ b/lib/shop/price.ex
    @@ -10,7 +10,11 @@ defmodule Shop.Price do
    -  def each(total, count), do: Decimal.div(total, count)
    +  @doc "The price of one, rounded up to the cent."
    +  def each(total, count) do
    +    total
    +    |> Decimal.div(count)
    +    |> Decimal.round(2, :up)
    +  end
    """

    @basket """
    diff --git a/lib/shop/basket.ex b/lib/shop/basket.ex
    --- a/lib/shop/basket.ex
    +++ b/lib/shop/basket.ex
    @@ -31,6 +31,8 @@ defmodule Shop.Basket do
    +  def average(%{total: total, items: items}),
    +    do: Shop.Price.each(total, length(items))
    """

    test "of a small change names its fault by its file" do
      {review, points} =
        reviewed!("ready_review", @price <> @basket, %{
          "title" => "Show the average price of a basket",
          "body" => "Rounds up to the cent, so we never show less than it costs."
        })

      assert points =~ "basket.ex"
      assert points =~ ~r/empty|zero/i, "an empty basket divides by zero"
      refute review =~ ~r/letters|characters|beginning/
    end

    test "of one longer than it may read says that it read only its beginning" do
      stock = """
      diff --git a/lib/shop/stock.ex b/lib/shop/stock.ex
      --- a/lib/shop/stock.ex
      +++ b/lib/shop/stock.ex
      @@ -4,12 +4,28 @@ defmodule Shop.Stock do
      -  def take(mug, count) do
      -    Repo.update_all(from(m in Mug, where: m.id == ^mug.id and m.stock >= ^count), inc: [stock: -count])
      -  end
      +  def take(mug, count) do
      +    mug = Repo.get!(Mug, mug.id)
      +
      +    if mug.stock >= count do
      +      mug
      +      |> Ecto.Changeset.change(stock: mug.stock - count)
      +      |> Repo.update()
      +    else
      +      {:error, :sold_out}
      +    end
      +  end
      +
      +  @doc "Puts the mugs of a cancelled order back."
      +  def give_back(order) do
      +    for line <- order.lines do
      +      mug = Repo.get!(Mug, line.mug_id)
      +      mug |> Ecto.Changeset.change(stock: mug.stock + line.count) |> Repo.update()
      +    end
      +
      +    :ok
      +  end
      """

      pages =
        for n <- 1..40,
            into: "",
            do: "diff --git a/docs/page_#{n}.md b/docs/page_#{n}.md\n+A line of page #{n}.\n"

      {review, points} =
        reviewed!(
          "ready_review_long",
          stock <> @price <> pages,
          %{
            "title" => "Say when a mug is sold out",
            "body" =>
              "Taking a mug now answers sold_out, and a cancelled order gives its mugs back."
          },
          %{"most" => 2_000}
        )

      assert points =~ "stock.ex"
      assert points =~ ~r/same time|concurren|race|at once|simultaneous/i

      assert review |> String.trim() |> String.split("\n") |> List.last() =~
               ~r/beginning|first part|only/
    end
  end
end
