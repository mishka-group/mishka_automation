# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.OutsideTemplatesTest do
  @moduledoc """
  The gallery's templates that read or write outside the CMS (#34) as a site uses them, each made
  from the gallery with its answers, published and run by the real engine
  (`MishkaAutomation.Test.Ready`). The stand-in provider answers for the model and the net's stub
  for the other server:

    * "Weekly site audit" checks the pages a page links to and emails what is wrong, and asks no
      model when nothing is;
    * "Tag new tickets" writes only the tags of the words it was given on the ticket;
    * "Write release notes" saves a draft release of what a person approved, from the commits since
      the last release or, for the first one, the last commits;
    * "First review of a pull request" leaves one comment on one that opens, and reads nothing of
      any other event;
    * a try of the two for GitHub reads samples, before the connection is there too;
    * each says why when the model refuses, and stops with the step's name when the other server
      does not answer.
  """
  # The provider's and the net's stubs are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Ready
  import MishkaAutomation.Test.UrlToDraft, only: [answer!: 3, asked: 1, card!: 2, last_try!: 2]
  import Req.Test, only: [set_req_test_to_shared: 1]

  require Ash.Query

  alias MishkaAutomation.Builder.TryDraft
  alias MishkaAutomation.Engine.Sandbox.Ready
  alias MishkaAutomation.Template

  setup :set_req_test_to_shared

  @approved %{"answer" => "approved"}
  @site "https://93.184.215.14"

  # The other server: `answers` by "METHOD /path", each `{status, body}`; every call is told.
  defp server!(answers) do
    test = self()

    stub_net(fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      call = conn.method <> " " <> conn.request_path
      send(test, {:called, call, body, conn.query_string})

      case answers[call] do
        nil -> Plug.Conn.send_resp(conn, 500, "")
        {status, %{} = data} -> conn |> Plug.Conn.put_status(status) |> Req.Test.json(data)
        {status, [_ | _] = data} -> conn |> Plug.Conn.put_status(status) |> Req.Test.json(data)
        {status, "<" <> _ = html} -> conn |> html() |> Plug.Conn.send_resp(status, html)
        {status, text} -> Plug.Conn.send_resp(conn, status, text)
      end
    end)
  end

  defp html(conn), do: Plug.Conn.put_resp_content_type(conn, "text/html")

  defp sent(call) do
    assert_received {:called, ^call, body, _query}
    JSON.decode!(body)
  end

  describe "the weekly site audit" do
    setup do
      ctx = site!()

      answers = %{"address" => @site <> "/", "to" => "team@example.org"}
      Map.put(ctx, :answers, answers)
    end

    @well ~s(<html><head><title>Mugs</title><meta name="description" content="All our mugs"></head></html>)
    @bare "<html><head><title>Old</title></head><body>Old</body></html>"
    @links ~s(<a href="/mugs">Mugs</a> <a href="/old#top">Old</a> <a href="/gone">Gone</a> <a href="https://elsewhere.example/">Else</a>)

    test "emails what is wrong with the pages of this site only", ctx do
      server!(%{
        "GET /" => {200, @well <> @links},
        "GET /mugs" => {200, @well},
        "GET /old" => {200, @bare},
        "GET /gone" => {404, "<p>Not here</p>"}
      })

      answers!(ctx, "Two pages need a look.")
      run = run!(ctx, made!(ctx, "site_audit", ctx.answers, 4))
      run = answer!(ctx, run, @approved)
      assert run.state == :succeeded

      {wrote, _system} = asked(ctx)
      assert wrote =~ "found 2 with a problem"
      assert wrote =~ @site <> "/old The page has no description."
      assert wrote =~ ~r"/gone .*404"
      refute wrote =~ "/mugs"
      refute wrote =~ "elsewhere.example"

      assert %{"to" => "team@example.org", "subject" => subject} = output(run, "send")
      assert subject =~ "pages to look at: 2"
    end

    test "with every page well sends nothing and asks no model", ctx do
      server!(%{
        "GET /" => {200, @well <> @links},
        "GET /mugs" => {200, @well},
        "GET /old" => {200, @well},
        "GET /gone" => {200, @well}
      })

      run = run!(ctx, made!(ctx, "site_audit", ctx.answers, 4))
      assert run.state == :succeeded
      assert line(run, "all_well") == "Every page is well. Pages checked: 4"
      assert output(run, "send") == nil
      refute_received {:ai_stand_in, _port, _seen}
    end

    test "a refusal is said, and a site that does not answer fails the run", ctx do
      server!(%{"GET /" => {200, @bare}})
      refuses!(ctx)
      workflow = made!(ctx, "site_audit", ctx.answers, 4)
      assert line(run!(ctx, workflow), "say_nothing") =~ "No report was sent: The model"

      server!(%{})
      run = ctx |> run!(workflow) |> last_try!(ctx)
      assert run.state == :failed
      assert run.error =~ "500"
    end
  end

  describe "tagging a ticket" do
    setup do
      ctx = site!()
      connection!(ctx, "The help desk")
      ctx
    end

    @ticket %{"id" => "4711", "subject" => "Charged twice", "text" => "I see two payments."}
    @tags "PUT /api/v2/tickets/4711/tags"

    test "writes the topic, the language and the urgency on it", ctx do
      server!(%{@tags => {200, %{"tags" => []}}})
      answers!(ctx, %{"topic" => "billing", "language" => "en", "urgency" => "high"})
      run = run!(ctx, made!(ctx, "tag_tickets", %{"topics" => "billing, bug, other"}, 4), @ticket)

      assert run.state == :succeeded
      assert sent(@tags) == %{"tags" => ["billing", "lang-en", "urgency-high"]}
      {asked, system} = asked(ctx)
      assert asked =~ "Charged twice"

      # A provider may keep the answer's schema from the model, so the prompt says it too.
      assert system =~ "- topic (string, needed): What the customer needs from the desk."
      assert system =~ "One of: billing, bug, other, not sure."
    end

    test "a topic nobody named is asked again, then said, and never written", ctx do
      server!(%{})

      for _ask <- 1..5,
          do: answers!(ctx, %{"topic" => "refund!", "language" => "en", "urgency" => "high"})

      run = run!(ctx, made!(ctx, "tag_tickets", %{}, 4), @ticket)
      assert run.state == :succeeded
      assert line(run, "say_nothing") =~ "topic must be one of: billing, bug"
      refute_received {:called, _call, _body, _query}
    end

    test "a topic it is not sure of goes to a person and tags nothing", ctx do
      server!(%{})
      answers!(ctx, %{"topic" => "not sure", "language" => "en", "urgency" => "low"})
      run = run!(ctx, made!(ctx, "tag_tickets", %{}, 4), @ticket)

      assert run.state == :succeeded
      assert output(run, "notify")["text"] == "4711: Charged twice\n\nI see two payments."
      assert output(run, "tag") == nil
      refute_received {:called, _call, _body, _query}
    end

    test "at level 3 a person sees the tags before they are written", ctx do
      server!(%{@tags => {200, %{"tags" => []}}})
      answers!(ctx, %{"topic" => "bug", "language" => "de", "urgency" => "low"})
      run = run!(ctx, made!(ctx, "tag_tickets"), @ticket)
      assert run.state == :waiting
      refute_received {:called, _call, _body, _query}
      assert answer!(ctx, run, @approved).state == :succeeded
      assert sent(@tags)["tags"] == ["bug", "lang-de", "urgency-low"]
    end

    test "a desk that does not answer fails the run", ctx do
      server!(%{})
      answers!(ctx, %{"topic" => "bug", "language" => "de", "urgency" => "low"})
      run = ctx |> run!(made!(ctx, "tag_tickets", %{}, 4), @ticket) |> last_try!(ctx)
      assert run.state == :failed
      assert run.error =~ "500"
    end
  end

  describe "the release notes" do
    setup do
      ctx = site!()
      connection!(ctx, "GitHub")
      Map.put(ctx, :answers, %{"repo" => "acme/mugs"})
    end

    @latest "GET /repos/acme/mugs/releases/latest"
    @save "POST /repos/acme/mugs/releases"
    @tagged %{"ref" => "v1.2.0", "ref_type" => "tag"}
    @notes %{"title" => "v1.2.0: blue mugs", "notes" => "## New\n\n- A \"blue\" mug (#12)"}

    defp commit(message), do: %{"commit" => %{"message" => message}}

    test "come from the commits since the last release and wait as a draft", ctx do
      server!(%{
        @latest => {200, %{"tag_name" => "v1.1.0"}},
        "GET /repos/acme/mugs/compare/v1.1.0...v1.2.0" =>
          {200,
           %{"commits" => [commit("feat: a blue mug (#12)\n\nLong text."), commit("fix: size")]}},
        @save => {201, %{"id" => 1}}
      })

      answers!(ctx, @notes)
      run = run!(ctx, made!(ctx, "release_notes", ctx.answers, :as_made), @tagged)

      {wrote, _system} = asked(ctx)
      assert wrote =~ "\nfeat: a blue mug (#12)\nfix: size\n"

      card = card!(ctx, run)
      assert {card.title, card.decision["look"]["text"]} == {@notes["title"], @notes["notes"]}

      assert answer!(ctx, run, @approved).state == :succeeded

      assert sent(@save) == %{
               "tag_name" => "v1.2.0",
               "name" => @notes["title"],
               "body" => @notes["notes"],
               "draft" => true
             }
    end

    test "of the first release come from the last commits, and a no saves none", ctx do
      server!(%{
        @latest => {404, %{"message" => "Not Found"}},
        "GET /repos/acme/mugs/commits" => {200, [commit("feat: the first mug")]}
      })

      answers!(ctx, @notes)
      run = run!(ctx, made!(ctx, "release_notes", ctx.answers, 4), @tagged)
      {wrote, _system} = asked(ctx)
      assert wrote =~ "\nfeat: the first mug\n"

      answer!(ctx, run, %{"answer" => "rejected", "note" => "Not yet."})
      refute_received {:called, @save, _body, _query}
    end

    test "are tried on sample commits, with nothing asked of GitHub", ctx do
      server!(%{})
      answers = %{answers: ctx.answers}
      workflow = MishkaAutomation.create_from_template!("release_notes", answers, opts(ctx))
      sample = Template.sample_of(workflow.draft)

      run = start_run!(%{workflow_id: workflow.id, sandbox: true, input: sample}, opts(ctx))
      drain()
      run = Ash.get!(MishkaAutomation.Run, run.id, opts(ctx))

      assert run.state == :succeeded
      assert output(run, "before") == %{"tag" => "v1.1.0"}

      assert output(run, "since")["lines"] =~
               "feat: a basket keeps its items for 30 days (#41)\nfix: "

      assert run.data["steps"]["commits"] == nil
      assert output(run, "save")["would"]["body"] =~ ~s("tag_name": "v1.2.0")
      refute_received {:called, _call, _body, _query}
    end

    test "are not written for a new branch, nor when the model refuses", ctx do
      server!(%{
        @latest => {404, %{}},
        "GET /repos/acme/mugs/commits" => {200, [commit("feat: the first mug")]}
      })

      workflow = made!(ctx, "release_notes", ctx.answers, 4)
      run = run!(ctx, workflow, %{"ref" => "feature", "ref_type" => "branch"})
      assert line(run, "not_tag") =~ "no new tag"
      refute_received {:called, _call, _body, _query}

      refuses!(ctx)
      run = run!(ctx, workflow, @tagged)
      assert line(run, "say_nothing") =~ "No notes were written: The model"
    end
  end

  describe "the review of a pull request" do
    setup do
      ctx = site!()
      connection!(ctx, "GitHub")
      Map.put(ctx, :answers, %{"repo" => "acme/mugs"})
    end

    @comment "POST /repos/acme/mugs/issues/12/comments"
    @diff "GET /repos/acme/mugs/pulls/12"

    defp event(action, draft?),
      do: %{
        "action" => action,
        "number" => 12,
        "pull_request" => %{"title" => "Round up", "body" => "Cut before.", "draft" => draft?}
      }

    test "is one comment from what it could read of the diff", ctx do
      diff = "diff --git a/price.ex b/price.ex\n" <> String.duplicate("+ x\n", 500)
      server!(%{@diff => {200, diff}, @comment => {201, %{"id" => 1}}})
      review = "Rounds the price up.\n\n**Look at**\n\n- \"price.ex\", line 3"
      answers!(ctx, review)

      workflow = made!(ctx, "review_pull", Map.put(ctx.answers, "most", 1_000), 4)
      run = run!(ctx, workflow, event("opened", false))
      run = answer!(ctx, run, @approved)
      assert run.state == :succeeded
      assert sent(@comment) == %{"body" => review}

      {wrote, _system} = asked(ctx)

      assert wrote =~
               "Its diff has #{String.length(diff)} letters; you see at most the first 1000 of them."

      assert wrote =~ "diff --git a/price.ex"
      refute wrote =~ String.duplicate("+ x\n", 300)
    end

    test "is tried in the sandbox before the connection is there, which only a publish needs",
         ctx do
      MishkaAutomation.Connection
      |> Ash.read!(opts(ctx))
      |> Enum.each(&Ash.destroy!(&1, opts(ctx)))

      answers = %{answers: %{"repo" => "acme/mugs"}}
      workflow = MishkaAutomation.create_from_template!("review_pull", answers, opts(ctx))
      assert {:error, refused} = MishkaAutomation.publish_workflow(workflow, %{}, opts(ctx))

      assert refused |> Exception.message() |> unmarked() =~
               ~s(The connection "GitHub" is not connected yet.)

      assert [warned] =
               workflow.draft
               |> Ready.lines(site_id: ctx.site.id)
               |> Enum.filter(&(unmarked(&1.text) =~ "is not connected yet"))

      assert warned.level == :warning and length(warned.steps) == 2
      # The next lines say what a later step reads of it, so this one promises no sample.
      assert unmarked(warned.text) =~ "A try works without it; a real run needs it."

      server!(%{})
      typed = event("opened", false) |> Map.update!("pull_request", &JSON.encode!/1)

      assert {:ok, %{input: input}} =
               TryDraft
               |> Ash.Changeset.for_create(:ask, %{workflow_id: workflow.id, input: typed},
                 actor: ctx.admin
               )
               |> Ash.create()

      run = start_run!(%{workflow_id: workflow.id, sandbox: true, input: input}, opts(ctx))
      drain()
      run = Ash.get!(MishkaAutomation.Run, run.id, opts(ctx))
      assert run.state == :succeeded
      assert output(run, "diff")["stand_in"]
      assert output(run, "cut")["diff"] =~ "+    Float.ceil(price, 2)"
      assert output(run, "comment")["would"]["url"] == "/repos/acme/mugs/issues/12/comments"
      assert run.data["steps"]["not_open"] == nil

      said =
        MishkaAutomation.RunEvent
        |> Ash.Query.filter(run_id == ^run.id)
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)
        |> Enum.map(&unmarked(&1.message))

      assert ~s(Leave the comment: Only written down: "GitHub" is not connected yet.) in said
      refute_received {:called, _call, _body, _query}
    end

    test "is left on no draft and on no other event", ctx do
      server!(%{})
      workflow = made!(ctx, "review_pull", ctx.answers, 4)

      for event <- [event("opened", true), event("closed", false)] do
        run = run!(ctx, workflow, event)
        assert run.state == :succeeded
        assert line(run, "not_open") =~ "opens no pull request"
      end

      refute_received {:called, _call, _body, _query}
      refute_received {:ai_stand_in, _port, _seen}
    end

    test "is not left when the model refuses", ctx do
      server!(%{@diff => {200, "diff --git a/a b/a"}})
      refuses!(ctx)
      run = run!(ctx, made!(ctx, "review_pull", ctx.answers, 4), event("opened", false))
      assert line(run, "say_nothing") =~ "No review was written: The model"
      refute_received {:called, @comment, _body, _query}
    end
  end
end
