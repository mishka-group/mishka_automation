# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.UrlToDraftTest do
  @moduledoc """
  The template "A URL to a draft blog post, with approval" (#269) as a site uses it: made from
  the gallery, published, started with a URL and run by the real engine against the stand-in
  provider (`MishkaAutomation.Test.AI`) and a stand-in of the blog
  (`MishkaAutomation.Test.BlogDesk`):

    * inside its budget it ends with a draft post the approver let through, made as the person
      who started the run;
    * "Ask for changes" goes back to the writing step with the note, at most twice, and the card
      then offers no third round; a note about the title changes the title of the card and of the
      post, and an answer that lost the text is asked again; one that gives back the last draft as
      it was is asked again too, and the card says when the model still changed nothing; Reject
      makes nothing;
    * a run that would pass its day's limit or its month's budget is stopped before the call, and
      at 80% the writing step runs on its cheaper model and its log says so;
    * while the site keeps the CMS's receipts, the step that made the draft names its own (#341);
    * a person of another site sees neither the run nor the draft;
    * a page inside this network is never asked, and one with no words ends before any model;
    * without the blog the template says so and is offered to nobody.

  The engine's jobs are drained in the test (`MishkaAutomation.Test.Engine.drain/1`).
  """
  # The blog, the stand-in's provider and the net's stub are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Spend
  import MishkaAutomation.Test.UrlToDraft
  import Req.Test, only: [set_req_test_to_shared: 1]

  require Ash.Query

  alias MishkaAutomation.{Budget, Template, Usage, Wait}
  alias MishkaAutomation.Decisions.Card
  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Test.{AI, BlogDesk, Receipts, UrlToDraft}
  alias MishkaAutomationWeb.Builder.{Audit, Document}
  alias MishkaCmsBuilder.Graph

  @key "url_to_draft"
  @url UrlToDraft.url()
  @draft "<p>The blue mug is back on Monday.</p>"

  setup :set_req_test_to_shared

  setup ctx do
    if ctx[:blog] != false, do: BlogDesk.install!()

    site = create_site_in!(ctx[:languages] || ["en"])

    admin =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:blog:post"],
        site_id: site.id
      )

    %{site: site, admin: admin, project: create_project!(actor: admin, tenant: site.id)}
    |> Map.merge(models!(site, admin, ctx[:prices] || %{}))
  end

  defp budgets(ctx, workflow) do
    Budget
    |> Ash.Query.filter(scope == :workflow and scope_id == ^workflow.id)
    |> Ash.Query.sort(period: :asc)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  test "a URL becomes a draft post after one approval, made as the person who started it", ctx do
    page!()
    facts!(ctx)
    writes!(ctx)

    run = run!(ctx, made!(ctx))
    assert run.state == :waiting

    {read, _system} = asked(ctx)
    assert read =~ "# Blue mugs are back\n\nThe blue mug is in stock again from Monday."
    refute read =~ "Home"

    {wrote, system} = asked(ctx)
    assert wrote =~ "Main points: [\"In stock from Monday\",\"350 ml, 12 euros\"]"
    assert wrote =~ "Source: #{@url}"
    assert system =~ "## Skill writing-a-blog-post"

    card = card!(ctx, run)
    assert card.title == "Blue mugs are back"
    assert card.decision["look"]["text"] == @draft
    assert card.decision["may_send_back"]
    assert Card.rounds_text(card.decision) == nil
    assert [%{"id" => "write"} | _earlier] = card.decision["back_to"]
    assert BlogDesk.posts(ctx.site.id) == []

    run = answer!(ctx, run, %{"answer" => "approved"})
    assert run.state == :succeeded

    assert [post] = BlogDesk.posts(ctx.site.id)
    assert {post.title, post.status, post.language} == {"Blue mugs are back", :draft, "en"}
    assert {post.slug, post.content} == {"blue-mugs-are-back-#{run.number}", @draft}
    assert post.made_by_id == ctx.admin.id
  end

  test "while the site keeps receipts, the draft's step names what the CMS verified", ctx do
    Receipts.install!(ctx.site.id)
    Receipts.keep!()
    page!()
    facts!(ctx)
    writes!(ctx)

    run = run!(ctx, made!(ctx))
    run = answer!(ctx, run, %{"answer" => "approved"})
    assert run.state == :succeeded
    assert [post] = BlogDesk.posts(ctx.site.id)

    # The tool step alone kept one: the page, the models and the card change nothing in the CMS.
    assert [%{type: "cms.tool_call", receipt_id: id}] =
             run |> step_runs(opts(ctx)) |> Enum.filter(& &1.receipt_id)

    assert {:ok, %{status: :verified, subject_id: subject}} =
             MishkaCmsCore.Agent.Receipts.get(id, create_user_with_permissions!(["*"]))

    assert subject == post.id
  end

  test "asking for changes writes again with the note and the last draft, twice at most", ctx do
    page!()
    facts!(ctx)
    for text <- [@draft, "<p>Second.</p>", "<p>Third.</p>"], do: writes!(ctx, text)

    run = run!(ctx, made!(ctx))
    _read = asked(ctx)
    {first, _system} = asked(ctx)
    refute first =~ "Shorter"

    run = answer!(ctx, run, changes("Shorter, please."))
    {second, _system} = asked(ctx)
    assert second =~ "nothing when this is the first one): Shorter, please."

    last = Regex.escape("Title: Blue mugs are back\nText:\n" <> @draft)
    assert second =~ ~r/<<<last_draft-[0-9a-f]{24}\n#{last}\nlast_draft-/
    assert second =~ "keep everything the note does not name word for word as it was"

    run = answer!(ctx, run, changes("Warmer."))
    {third, _system} = asked(ctx)
    assert third =~ "Warmer."
    assert third =~ "<p>Second.</p>"

    card = card!(ctx, run)
    refute card.decision["may_send_back"]
    assert unmarked(Card.rounds_text(card.decision)) =~ "All 2 rounds of changes are used."
    assert {:error, _said} = MishkaAutomation.answer_wait(card, changes("Again."), opts(ctx))

    run = answer!(ctx, run, %{"answer" => "approved"})
    assert run.state == :succeeded
    assert [%{content: "<p>Third.</p>"}] = BlogDesk.posts(ctx.site.id)
  end

  test "a change of the title is on the next card and in the post, its slug too", ctx do
    page!()
    facts!(ctx)
    writes!(ctx)
    writes!(ctx, @draft, "News: blue mugs are back")

    run = run!(ctx, made!(ctx))
    assert card!(ctx, run).title == "Blue mugs are back"

    run = answer!(ctx, run, changes(~s(Begin the title with "News:".)))
    assert [%{"id" => "write"} | _earlier] = card!(ctx, run).decision["back_to"]
    assert card!(ctx, run).title == "News: blue mugs are back"

    run = answer!(ctx, run, %{"answer" => "approved"})
    assert run.state == :succeeded
    assert [post] = BlogDesk.posts(ctx.site.id)
    assert post.title == "News: blue mugs are back"
    assert post.slug == "news-blue-mugs-are-back-#{run.number}"
  end

  describe "a change round whose answer holds only the title as its text" do
    setup ctx do
      page!()
      facts!(ctx)
      writes!(ctx)
      run = run!(ctx, made!(ctx))
      for _call <- 1..2, do: asked(ctx)
      writes!(ctx, "News", "News")
      %{run: run}
    end

    test "is asked again, and the card keeps the whole text", ctx do
      writes!(ctx, @draft, "News")
      run = answer!(ctx, ctx.run, changes("The title is News."))

      _only_title = asked(ctx)
      assert %{body: %{"messages" => messages}} = AI.assert_asked(ctx.stand_in)

      assert messages |> List.last() |> JSON.encode!() |> unmarked() =~
               "text holds only the title"

      card = card!(ctx, run)
      assert {card.title, card.decision["look"]["text"]} == {"News", @draft}
    end

    test "twice ends with no draft and a line that says why", ctx do
      writes!(ctx, "<h1>News</h1><p></p>", "News")
      run = answer!(ctx, ctx.run, changes("The title is News."))

      assert run.state == :succeeded
      assert run.data["steps"]["write"]["outcome"] == "invalid"
      assert card!(ctx, run) == nil
      assert BlogDesk.posts(ctx.site.id) == []
    end
  end

  describe "a change round that gives back the last draft as it was" do
    setup ctx do
      page!()
      facts!(ctx)
      writes!(ctx)
      run = run!(ctx, made!(ctx))
      for _call <- 1..2, do: asked(ctx)
      writes!(ctx, @draft <> "\n")
      %{run: run}
    end

    defp chips(ctx, run), do: Enum.map(card!(ctx, run).decision["chips"], &unmarked/1)

    test "is asked once more with the note, and the card shows what changed", ctx do
      longer = @draft <> "<p>This page is a test.</p>"
      writes!(ctx, longer)
      run = answer!(ctx, ctx.run, changes("Say that this page is a test."))

      _same = asked(ctx)
      assert %{body: %{"messages" => messages}} = AI.assert_asked(ctx.stand_in)
      said = messages |> List.last() |> JSON.encode!() |> unmarked()
      assert said =~ "nothing changed"
      assert said =~ "Say that this page is a test."

      assert card!(ctx, run).decision["look"]["text"] == longer
      refute "The model changed nothing after your note." in chips(ctx, run)
    end

    test "twice says so on the next card, and the round counts", ctx do
      writes!(ctx)
      run = answer!(ctx, ctx.run, changes("Say that this page is a test."))

      card = card!(ctx, run)
      assert card.decision["look"]["text"] == @draft
      assert "The model changed nothing after your note." in chips(ctx, run)
      assert card.decision["may_send_back"]

      writes!(ctx, "<p>Second.</p>")
      run = answer!(ctx, run, changes("Write it again."))
      refute "The model changed nothing after your note." in chips(ctx, run)
      refute card!(ctx, run).decision["may_send_back"]
    end

    test "and then one that does not fit keeps the last draft and says so", ctx do
      writes!(ctx, "", "Blue mugs are back")
      run = answer!(ctx, ctx.run, changes("Say that this page is a test."))

      assert card!(ctx, run).decision["look"]["text"] == @draft
      assert "The model changed nothing after your note." in chips(ctx, run)
    end
  end

  test "a person's note may add what the facts do not hold, and the page's words may not", ctx do
    page!()
    facts!(ctx)
    writes!(ctx)
    run!(ctx, made!(ctx))
    _read = asked(ctx)
    {_wrote, system} = asked(ctx)

    assert system =~ "The editor's note comes before these rules"
    assert system =~ "Only the note may do that"
  end

  test "the Audit has nothing to say of its steps as they were made", ctx do
    {:ok, graph} = made!(ctx).draft |> Document.to_graph() |> Graph.builder()
    found = graph |> Graph.dump() |> Audit.findings(%{actor: ctx.admin, site_id: ctx.site.id})
    assert for(%{level: level, node: _id} = row <- found, level != :note, do: row) == []
  end

  test "a model that writes the title above the text as well does not put it in the post", ctx do
    page!()
    facts!(ctx)
    writes!(ctx, "<h1>Blue mugs are back</h1>\n" <> @draft)

    run = run!(ctx, made!(ctx))
    assert card!(ctx, run).decision["look"]["text"] == @draft
    assert answer!(ctx, run, %{"answer" => "approved"}).state == :succeeded
    assert [%{content: @draft}] = BlogDesk.posts(ctx.site.id)
  end

  test "a page drafted twice makes two posts, each with its run's number in its slug", ctx do
    page!()
    workflow = made!(ctx)

    slugs =
      for _draft <- 1..2 do
        facts!(ctx)
        writes!(ctx)
        run = run!(ctx, workflow)
        run = answer!(ctx, run, %{"answer" => "approved"})
        assert run.state == :succeeded
        "blue-mugs-are-back-#{run.number}"
      end

    posts = BlogDesk.posts(ctx.site.id)
    assert posts |> Enum.map(& &1.slug) |> Enum.sort() == Enum.sort(slugs)
    assert Enum.map(posts, & &1.title) == ["Blue mugs are back", "Blue mugs are back"]
  end

  describe "a title the blog's address cannot hold as it is still makes the approved post:" do
    defp posted!(ctx, facts) do
      page!()
      facts!(ctx, Map.merge(%{"points" => ["One."], "language" => "en"}, facts))
      writes!(ctx, @draft, facts["title"])
      run = answer!(ctx, run!(ctx, made!(ctx)), %{"answer" => "approved"})
      assert run.state == :succeeded
      assert [post] = BlogDesk.posts(ctx.site.id)
      assert post.title == facts["title"]
      {post.slug, run.number}
    end

    test "a long one is cut to whole words and keeps the run's number", ctx do
      title = String.trim(String.duplicate("mugs ", 100))
      {slug, number} = posted!(ctx, %{"title" => title})
      assert slug == String.duplicate("mugs-", 24) <> "#{number}"
    end

    test "one whose letters the address writes as two", ctx do
      {slug, number} = posted!(ctx, %{"title" => String.duplicate("ß", 500), "language" => "de"})
      assert slug == String.duplicate("ss", 120) <> "-#{number}"
    end

    @tag languages: ["en", "ar"]
    test "an Arabic one on a site that publishes in Arabic", ctx do
      title = String.trim(String.duplicate("أكواب زرقاء جديدة ", 27))
      {slug, number} = posted!(ctx, %{"title" => title, "language" => "ar"})
      assert String.starts_with?(slug, "أكواب-زرقاء-جديدة-")
      assert String.ends_with?(slug, "-#{number}")
      assert length(String.codepoints(slug)) <= 125
    end

    test "an Arabic one on a site that does not, by the number alone", ctx do
      {slug, number} = posted!(ctx, %{"title" => "أكواب زرقاء", "language" => "ar"})
      assert slug == "#{number}"
    end

    test "one with only symbols, by the number alone", ctx do
      {slug, number} = posted!(ctx, %{"title" => "★ ★ ★ !!!"})
      assert slug == "#{number}"
    end
  end

  test "a rejected draft makes no post", ctx do
    page!()
    facts!(ctx)
    writes!(ctx)
    run = run!(ctx, made!(ctx))

    assert %{state: :cancelled} = answer!(ctx, run, %{"answer" => "rejected", "note" => "No."})
    assert BlogDesk.posts(ctx.site.id) == []
  end

  describe "its budget" do
    test "a month's and a day's cap are the workflow's own, from the answers", ctx do
      workflow = made!(ctx, %{"budget" => 30, "day_limit" => 2})

      assert [%{period: :day} = day, %{period: :month} = month] =
               ctx |> budgets(workflow) |> Enum.sort_by(& &1.period)

      assert Decimal.equal?(day.cap, 2) and Decimal.equal?(month.cap, 30)

      assert {month.warn_at, month.at_limit, month.set_by_id} ==
               {80, :cheaper, ctx.admin.id}
    end

    test "a try has none until the person creates the workflow", ctx do
      try = MishkaAutomation.create_from_template!(@key, %{answers: %{}, try: true}, opts(ctx))
      assert budgets(ctx, try) == []
      {:ok, kept} = MishkaAutomation.Scope.update(try, :keep_template, ctx.admin)
      assert length(budgets(ctx, kept)) == 2
    end

    test "an editor who may not set a budget still gets the template's", ctx do
      editor =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      Generator.generate(
        Generator.project_member(
          project_id: ctx.project.id,
          user_id: editor.id,
          role: :editor,
          tenant: ctx.site.id,
          actor: ctx.admin
        )
      )

      workflow =
        MishkaAutomation.create_from_template!(
          @key,
          %{project_id: ctx.project.id},
          opts(ctx, editor)
        )

      assert [month, _day] = budgets(ctx, workflow)

      assert {:error, %Ash.Error.Forbidden{}} =
               MishkaAutomation.change_budget(month, %{cap: 400}, opts(ctx, editor))
    end

    # Every token of the small model costs so much that one call's worst case passes the cap.
    @tag prices: %{"stand-in-small" => {"0", "10000"}, "stand-in-large" => {"0", "10000"}}
    @tag :capture_log
    test "a run that would pass it is stopped before the provider is asked", ctx do
      page!()
      run = tried!(ctx, made!(ctx, %{"day_limit" => 1}))

      assert run.state == :failed
      refute_received {:ai_stand_in, _port, _seen}

      assert [] =
               Usage
               |> Ash.Query.filter(run_id == ^run.id)
               |> Ash.read!(tenant: ctx.site.id, authorize?: false)

      assert BlogDesk.posts(ctx.site.id) == []
    end

    test "at 80% the writing step runs on its cheaper model and the run says so", ctx do
      page!()
      workflow = made!(ctx, %{"budget" => 10, "day_limit" => 10})
      usage!(ctx.site, cost: "8.50", workflow_id: workflow.id)
      facts!(ctx)
      writes!(ctx)

      run = run!(ctx, workflow)
      assert run.state == :waiting
      output = run.data["steps"]["write"]["output"]
      assert output["model"] == "stand-in-large"
      assert output["fell_back"]["why"] == "budget"

      assert MishkaAutomation.RunEvent
             |> Ash.Query.filter(run_id == ^run.id and kind == "model_call")
             |> Ash.read!(tenant: ctx.site.id, authorize?: false)
             |> Enum.any?(&(&1.message =~ "The cheaper model was used"))
    end
  end

  test "a person of another site sees neither the run nor the draft", ctx do
    page!()
    facts!(ctx)
    writes!(ctx)
    run = run!(ctx, made!(ctx))
    other_site = create_site!()

    other =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:blog:post"],
        site_id: other_site.id
      )

    card = card!(ctx, run)

    for tenant <- [other_site.id, ctx.site.id] do
      assert {:error, _none} = MishkaAutomation.get_run(run.id, actor: other, tenant: tenant)
      assert {:error, _none} = Ash.get(Wait, card.id, actor: other, tenant: tenant)
    end

    assert {:error, _refused} =
             MishkaAutomation.answer_wait(card, %{"answer" => "approved"},
               actor: other,
               tenant: ctx.site.id
             )

    assert %{state: :waiting} = reload(ctx, run)
  end

  @tag :capture_log
  test "someone who may not write posts starts nothing, and no model is paid", ctx do
    workflow = made!(ctx)

    starter =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

    start = %{workflow_id: workflow.id, input: %{"url" => @url}}

    assert {:error, refused} = MishkaAutomation.start_run(start, opts(ctx, starter))

    assert unmarked(Exception.message(refused)) =~
             "The person this runs as may not create a blog post."

    assert MishkaAutomation.list_runs!(opts(ctx)) == []
  end

  @tag :capture_log
  test "a right taken away while the run waits: the blog itself refuses the post", ctx do
    page!()
    facts!(ctx)
    writes!(ctx)
    workflow = made!(ctx)
    may = ["admin:dashboard:automation:*"]

    starter =
      create_user_with_permissions!(["admin:dashboard:blog:post" | may], site_id: ctx.site.id)

    run = start_run!(%{workflow_id: workflow.id, input: %{"url" => @url}}, opts(ctx, starter))
    drain()

    starter
    |> Ash.Changeset.for_update(
      :assign_permissions,
      %{permission_ids: Enum.map(may, &named_permission!(&1).id)},
      authorize?: false,
      tenant: ctx.site.id
    )
    |> Ash.update!()

    run = ctx |> answer!(run, %{"answer" => "approved"}) |> last_try!(ctx)

    assert run.state == :failed
    assert BlogDesk.posts(ctx.site.id) == []
  end

  # How many times the run asked for its page.
  defp tries(ctx, run) do
    MishkaAutomation.StepRun
    |> Ash.Query.filter(run_id == ^run.id and step_id == "fetch")
    |> Ash.count!(tenant: ctx.site.id, authorize?: false)
  end

  @tag :capture_log
  test "an address inside this network is refused and never asked", ctx do
    test = self()

    stub_net(fn conn ->
      send(test, :reached)
      Plug.Conn.send_resp(conn, 200, "a page")
    end)

    workflow = made!(ctx)

    for url <- [
          "http://127.0.0.1:4030/admin",
          "http://169.254.169.254/latest/",
          "file:///etc/hosts"
        ] do
      run = run!(ctx, workflow, url)
      assert run.state == :failed, "#{url} is tried again"
      assert tries(ctx, run) == 1
    end

    refute_received :reached
    refute_received {:ai_stand_in, _port, _seen}
  end

  describe "a page that cannot be read:" do
    @describetag :capture_log

    defp answers!(status), do: stub_net(&Plug.Conn.send_resp(&1, status, "no page"))

    test "one the server says is not there fails at its first try", ctx do
      answers!(404)
      run = run!(ctx, made!(ctx))

      assert run.state == :failed
      assert unmarked(run.error) =~ "The server answered 404."
      assert tries(ctx, run) == 1
    end

    test "a busy server and one that does not answer in time are tried again", ctx do
      workflow = made!(ctx)

      answers!(503)
      assert %{state: :waiting} = run = run!(ctx, workflow)
      assert last_try!(run, ctx).state == :failed
      assert tries(ctx, run) == 3

      stub_net(&Req.Test.transport_error(&1, :timeout))
      assert %{state: :waiting} = run!(ctx, workflow)
    end
  end

  test "a page with no words ends with a line that says so, before any model", ctx do
    page!("<html><body><script>draw()</script></body></html>")
    run = run!(ctx, made!(ctx))

    assert run.state == :succeeded

    assert unmarked(run.data["steps"]["no_words"]["output"]["message"]) ==
             "No draft was made. The page has no text to read: #{@url}"

    refute Map.has_key?(run.data["steps"], "facts")
    refute_received {:ai_stand_in, _port, _seen}
  end

  describe "a model that gives nothing to approve ends the run on a line that says why:" do
    # The model refuses, and so does its fallback.
    defp refuses!(ctx), do: for(_model <- 1..2, do: AI.expect_call(ctx.stand_in, :refusal))

    defp no_draft!(ctx) do
      run = run!(ctx, made!(ctx))
      assert run.state == :succeeded
      assert card!(ctx, run) == nil
      assert BlogDesk.posts(ctx.site.id) == []
      unmarked(run.data["steps"]["no_draft"]["output"]["message"])
    end

    test "no facts", ctx do
      page!()
      refuses!(ctx)
      assert no_draft!(ctx) == "No draft was made: The model stand-in-small refused to answer."
    end

    test "facts that do not fit, twice", ctx do
      page!()
      for _try <- 1..2, do: facts!(ctx, %{"title" => 5})
      assert no_draft!(ctx) =~ "title must be a text."
    end

    test "a title or a language the blog would refuse, twice", ctx do
      page!()

      facts = %{
        "title" => String.duplicate("a", 501),
        "points" => [],
        "language" => "Portuguese (Brazil)"
      }

      for _try <- 1..2, do: facts!(ctx, facts)
      said = no_draft!(ctx)
      assert said =~ "title must be at most 500 letters."
      assert said =~ "language must be at most 10 letters."
    end

    test "no title", ctx do
      page!()
      for _try <- 1..2, do: facts!(ctx, %{"title" => " ", "points" => [], "language" => "en"})
      assert no_draft!(ctx) =~ "title is needed."
    end

    test "a draft whose title the blog would refuse, twice", ctx do
      page!()
      facts!(ctx)
      for _try <- 1..2, do: writes!(ctx, @draft, String.duplicate("a", 501))
      assert no_draft!(ctx) =~ "title must be at most 500 letters."
    end

    test "no draft", ctx do
      page!()
      facts!(ctx)
      refuses!(ctx)
      assert no_draft!(ctx) == "No draft was made: The model stand-in-small refused to answer."
    end
  end

  describe "without the blog" do
    @describetag blog: false

    test "it says so, and is offered to nobody", ctx do
      context = %{actor: ctx.admin, site_id: ctx.site.id}
      entry = context |> Template.list() |> Enum.find(&(&1.key == @key))
      assert unmarked(entry.refused) == "It needs Mishka Blog, which is not installed."

      state = %{current_user: ctx.admin}
      offered = state |> MishkaAutomationWeb.Pickers.templates() |> Enum.flat_map(&elem(&1, 1))
      refute Enum.any?(offered, fn {_name, key} -> key == @key end)
      assert Enum.any?(offered, fn {_name, key} -> key == "daily_digest" end)

      assert {:error, error} =
               MishkaAutomation.create_from_template(@key, %{answers: %{}}, opts(ctx))

      assert error |> Exception.message() |> unmarked() =~
               "It needs Mishka Blog, which is not installed."
    end
  end

  test "the editor opens it as it was made, with no group renamed", ctx do
    assert Document.renamed_groups(made!(ctx).draft) == []
  end

  test "a master makes it on the site they pick, with its budgets there", ctx do
    master = create_user_with_permissions!(["*"], site_id: nil)

    workflow =
      MishkaAutomation.master_create_from_template!(
        @key,
        %{site_id: ctx.site.id, project_id: ctx.project.id},
        actor: master
      )

    assert workflow.site_id == ctx.site.id
    assert length(budgets(ctx, workflow)) == 2
  end
end
