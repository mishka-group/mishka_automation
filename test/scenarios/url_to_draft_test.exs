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
      then offers no third round; Reject makes nothing;
    * a run that would pass its day's limit or its month's budget is stopped before the call, and
      at 80% the writing step runs on its cheaper model and its log says so;
    * a person of another site sees neither the run nor the draft;
    * a page inside this network is never asked, and one with no words ends before any model;
    * without the blog the template says so and is offered to nobody.

  The engine's jobs are drained in the test (`MishkaAutomation.Test.Engine.drain/1`).
  """
  # The blog, the stand-in's provider and the net's stub are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Spend
  import Req.Test, only: [set_req_test_to_shared: 1]

  require Ash.Query

  alias MishkaAutomation.{Budget, Run, Template, Usage, Wait}
  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Test.{AI, BlogDesk}

  @key "url_to_draft"
  @url "http://93.184.215.14/news/mugs"
  @page """
  <html lang="en"><head><title>Blue mugs are back</title></head>
  <body><nav><a href="/">Home</a></nav>
  <h1>Blue mugs are back</h1><p>The blue mug is in stock again from Monday.</p>
  <p>It holds 350 ml and costs 12 euros.</p></body></html>
  """
  @facts %{
    "title" => "Blue mugs are back",
    "points" => ["In stock from Monday", "350 ml, 12 euros"],
    "language" => "en"
  }
  @draft "<p>The blue mug is back on Monday.</p>"

  setup :set_req_test_to_shared

  setup ctx do
    if ctx[:blog] != false, do: BlogDesk.install!()

    site = create_site!()

    admin =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:blog:post"],
        site_id: site.id
      )

    %{site: site, admin: admin, project: create_project!(actor: admin, tenant: site.id)}
    |> Map.merge(models!(site, admin, ctx[:prices] || %{}))
  end

  # The site's `default` and `fast_cheap` jobs on one stand-in, the fallback the cheaper model.
  defp models!(site, admin, prices) do
    stand_in = AI.stand_in!()
    base = [actor: admin, tenant: site.id]
    %{models: models} = AI.provider!(stand_in, [fallback: true, prices: prices] ++ base)

    [
      job: "fast_cheap",
      model_id: models["stand-in-small"].id,
      fallback_id: models["stand-in-large"].id
    ]
    |> Kernel.++(base)
    |> Generator.model_job()
    |> Generator.generate()

    %{stand_in: stand_in}
  end

  defp made!(ctx, answers \\ %{}) do
    answers = Map.merge(%{"approver" => "user:" <> ctx.admin.id}, answers)
    workflow = MishkaAutomation.create_from_template!(@key, %{answers: answers}, opts(ctx))
    assert workflow.draft_problems == []
    {:ok, published} = MishkaAutomation.publish_workflow(workflow, %{}, opts(ctx))
    # At level 1, where every template starts, each step waits for a person first.
    at_level!(published, 2)
  end

  defp run!(ctx, workflow, url \\ @url) do
    run = start_run!(%{workflow_id: workflow.id, input: %{"url" => url}}, opts(ctx))
    drain()
    reload(ctx, run)
  end

  # The run once its failed step had its last try: each wait before the next one ends at once, as
  # if its time had come.
  defp tried!(ctx, workflow, url \\ @url), do: ctx |> run!(workflow, url) |> last_try!(ctx)

  defp last_try!(%{state: :waiting} = run, ctx) do
    run.id
    |> timer!(ctx)
    |> Ash.Changeset.for_update(:expire, %{},
      tenant: ctx.site.id,
      context: %{private: %{ash_oban?: true}},
      authorize?: false
    )
    |> Ash.update!()

    drain()
    ctx |> reload(run) |> last_try!(ctx)
  end

  defp last_try!(run, _ctx), do: run

  defp timer!(run_id, ctx) do
    Wait
    |> Ash.Query.filter(run_id == ^run_id and state == :open and kind == :timer)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false, not_found_error?: true)
  end

  defp reload(ctx, run), do: Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false)

  defp page!(body \\ @page), do: stub_net(&Plug.Conn.send_resp(&1, 200, body))

  defp facts!(ctx, facts \\ @facts),
    do: AI.expect_call(ctx.stand_in, {:text, JSON.encode!(facts), usage: %{in: 100, out: 50}})

  defp writes!(ctx, text \\ @draft),
    do: AI.expect_call(ctx.stand_in, {:text, text, usage: %{in: 100, out: 50}})

  defp card!(ctx, run) do
    Wait
    |> Ash.Query.filter(run_id == ^run.id and state == :open)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  defp answer!(ctx, run, answer) do
    ctx
    |> card!(run)
    |> MishkaAutomation.answer_wait!(answer, opts(ctx))

    drain()
    reload(ctx, run)
  end

  defp changes(note), do: %{"answer" => "changes", "back_to" => "write", "note" => note}

  # What the model was sent as the step's one message.
  defp asked(ctx) do
    %{body: body} = AI.assert_asked(ctx.stand_in)
    {said(body["messages"]), inspect(body["system"])}
  end

  defp said([%{"content" => content}]) when is_binary(content), do: content
  defp said([%{"content" => [%{"text" => text}]}]), do: text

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
    assert [%{"id" => "write"} | _earlier] = card.decision["back_to"]
    assert BlogDesk.posts(ctx.site.id) == []

    run = answer!(ctx, run, %{"answer" => "approved"})
    assert run.state == :succeeded

    assert [post] = BlogDesk.posts(ctx.site.id)
    assert {post.title, post.status, post.language} == {"Blue mugs are back", :draft, "en"}
    assert {post.slug, post.content} == {"blue-mugs-are-back", @draft}
    assert post.made_by_id == ctx.admin.id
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
    assert second =~ ~r/<<<last_draft-[0-9a-f]{24}\n#{Regex.escape(@draft)}\nlast_draft-/

    run = answer!(ctx, run, changes("Warmer."))
    {third, _system} = asked(ctx)
    assert third =~ "Warmer."
    assert third =~ "<p>Second.</p>"

    card = card!(ctx, run)
    refute card.decision["may_send_back"]
    assert {:error, _said} = MishkaAutomation.answer_wait(card, changes("Again."), opts(ctx))

    run = answer!(ctx, run, %{"answer" => "approved"})
    assert run.state == :succeeded
    assert [%{content: "<p>Third.</p>"}] = BlogDesk.posts(ctx.site.id)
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

      assert {month.warn_at, month.cheaper_at_warning, month.set_by_id} ==
               {80, true, ctx.admin.id}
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
  test "someone who may not write posts starts it, and the blog refuses the post", ctx do
    page!()
    facts!(ctx)
    writes!(ctx)
    workflow = made!(ctx)

    starter =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

    run =
      start_run!(%{workflow_id: workflow.id, input: %{"url" => @url}}, opts(ctx, starter))

    drain()
    run = ctx |> answer!(run, %{"answer" => "approved"}) |> last_try!(ctx)

    assert run.state == :failed
    assert BlogDesk.posts(ctx.site.id) == []
  end

  @tag :capture_log
  test "an address inside this network is refused and never asked", ctx do
    test = self()

    stub_net(fn conn ->
      send(test, :reached)
      Plug.Conn.send_resp(conn, 200, @page)
    end)

    workflow = made!(ctx)

    for url <- [
          "http://127.0.0.1:4030/admin",
          "http://169.254.169.254/latest/",
          "file:///etc/hosts"
        ] do
      assert %{state: :failed} = tried!(ctx, workflow, url), url
    end

    refute_received :reached
    refute_received {:ai_stand_in, _port, _seen}
  end

  test "a page with no words ends with a line that says so, before any model", ctx do
    page!("<html><body><script>draw()</script></body></html>")
    run = run!(ctx, made!(ctx))

    assert run.state == :succeeded
    assert Map.has_key?(run.data["steps"], "no_words")
    refute Map.has_key?(run.data["steps"], "facts")
    refute_received {:ai_stand_in, _port, _seen}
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
