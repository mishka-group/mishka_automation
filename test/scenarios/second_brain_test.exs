# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.SecondBrainTest do
  @moduledoc """
  The three "Second brain" templates (#317), each made from the gallery, tried in the sandbox with
  no key, and run by the real engine against the stand-in provider:

    * the scenario of the whole Knowledge stage: a link is saved with its summary, tags and source,
      a person approves the note, and "Ask your notes" finds it by meaning with a question that
      shares no word with it and answers with that note as its source. A person of the site who may
      not read that memory and a person of another site find nothing;
    * a transcript, or a recording picked in Run now, becomes a note of what was decided, what is
      open and who does what;
    * a page that is not reached, nothing to read, a refusal, a file that is gone and a question the
      notes do not answer keep and invent nothing, and the run says why.

  The engine's jobs are drained in the test (`MishkaAutomation.Test.Engine.drain/1`).
  """
  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.Knowledge, except: [note!: 1, note!: 2]
  import MishkaAutomation.Test.SecondBrain

  import MishkaAutomation.Test.UrlToDraft,
    only: [last_try!: 2, models!: 2, opens!: 2, page!: 1, signed: 3, trusted_webhook!: 2, url: 0]

  import Plug.Conn, only: [put_req_header: 3]
  import Req.Test, only: [set_req_test_to_shared: 1]

  require Ash.Query

  alias MishkaAutomation.{KnowledgeMemory, Run, Template, Usage}
  alias MishkaAutomation.Test.{AI, AIStandIn, KnowledgePageCase}
  alias MishkaAutomationWeb.Builder.{Audit, Document}
  alias MishkaCmsBuilder.Graph

  @workflow "/admin/dashboard/automation/workflows/"
  @templates ~w(save_article meeting_notes ask_notes)
  @page """
  <html lang="en"><head><title>Prices | Northlight</title></head>
  <body><nav><a href="/">Home</a></nav>
  <h1>New tariffs from May</h1><p>The desk lamp goes from 79 to 89 euros on 4 May.</p>
  <p>Delivery stays free above 50 euros.</p></body></html>
  """
  @article %{
    "title" => "Northlight raises the desk lamp to 89 euros",
    "summary" => "Northlight sells the desk lamp for 89 euros from 4 May, up from 79.",
    "points" => ["Delivery stays free above 50 euros.", "The other lamps keep their tariff."],
    "tags" => ["Prices", "competitor"]
  }
  @meeting %{
    "title" => "The price list goes live on Monday",
    "summary" => "The price list is published on Monday. The old mugs wait for next week.",
    "decisions" => ["The price list is published on Monday."],
    "questions" => ["Do we keep the old mugs?"],
    "tasks" => ["Oscar: tell the shops before Friday"],
    "tags" => ["price list"]
  }

  setup :set_req_test_to_shared

  setup ctx do
    admin =
      create_user_with_permissions!(
        KnowledgePageCase.admin_permissions() ++
          ["admin:dashboard:automation:*", "admin:dashboard:runtime:media"],
        site_id: ctx.site.id
      )

    project = create_project!(%{name: "Shop"}, actor: admin, tenant: ctx.site.id)
    {:ok, _made} = MishkaAutomation.Knowledge.ensure_memories(ctx.site.id)
    Map.merge(%{admin: admin, project: project}, models!(ctx.site, admin))
  end

  defp answered(sentence),
    do: %{"answered" => true, "sentences" => [%{"text" => sentence, "sources" => [1]}]}

  defp approved!(note, ctx) do
    request = share_request(note)
    assert {:ok, %{state: :approved}} = decide_share(request, "approved", ctx.master)
    index!(ctx.site)
    embed!(ctx.site)
  end

  describe "the scenario of the stage" do
    test "a saved article is found by meaning by a later run, and by nobody who may not read it",
         ctx do
      stub_embedder(ctx.site, [["tariffs", "89 euros", "expensive"], ["refund", "money back"]])
      page!(@page)
      answers!(ctx, @article)

      run = run!(ctx, made!(ctx, "save_article"), %{"url" => url()})
      assert run.state == :succeeded

      assert [{note, text}] = kept(run)
      assert note.title == @article["title"]
      assert note.summary == @article["summary"]
      assert note.tags == ["prices", "competitor"]
      assert {note.source, note.scope, note.project_id} == {url(), :project, ctx.project.id}
      assert note.state == :needs_approval, "a workflow's note waits for a person"

      assert text ==
               @article["summary"] <>
                 "\n\n- Delivery stays free above 50 euros.\n- The other lamps keep their tariff."

      %{body: asked} = AI.assert_asked(ctx.stand_in)
      assert inspect(asked["messages"]) =~ "The desk lamp goes from 79 to 89 euros on 4 May."
      refute inspect(asked["messages"]) =~ "Home"

      approved!(note, ctx)

      question = "Who became more expensive?"
      answers!(ctx, answered("Northlight, whose desk lamp costs 89 euros from 4 May."))
      asks = run!(ctx, made!(ctx, "ask_notes"), %{"question" => question})

      assert asks.state == :succeeded
      assert %{"mode" => "hybrid", "hits" => [%{"note_id" => found}]} = output(asks, "find")
      assert found == note.id

      assert %{"text" => answer, "cited" => [%{"note_id" => ^found}]} = output(asks, "answer")
      assert answer =~ "costs 89 euros from 4 May [1]."
      assert answer =~ "[1] " <> note.title

      reader(ctx.site) |> search(question) |> refute_found(note)
      other = create_site!()
      stranger = reader(other, permissions: ["admin:dashboard:automation:*"])
      stranger |> search(question) |> refute_found(note) |> refute_leaks(stranger)
    end

    test "each answer is of the site that asked: another site's run finds none of these notes",
         ctx do
      page!(@page)
      answers!(ctx, @article)
      run = run!(ctx, made!(ctx, "save_article"), %{"url" => url()})
      assert [{note, _text}] = kept(run)
      approved!(note, ctx)

      site = create_site!()
      admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
      create_project!(%{name: "Shop"}, actor: admin, tenant: site.id)
      {:ok, _made} = MishkaAutomation.Knowledge.ensure_memories(site.id)
      theirs = Map.merge(%{site: site, admin: admin}, models!(site, admin))

      asks = run!(theirs, made!(theirs, "ask_notes"), %{"question" => "desk lamp 89 euros"})
      assert {asks.state, outcome(asks, "find")} == {:succeeded, "nothing"}
      assert outcome(asks, "answer") == nil
    end
  end

  describe "the gallery" do
    test "counts the three under Second brain, each with what it needs and nothing to repair",
         ctx do
      context = %{site_id: ctx.site.id, actor: ctx.admin}
      entries = context |> Template.list() |> Enum.filter(&(&1.group == "Second brain"))
      assert Enum.map(entries, & &1.key) == @templates

      for entry <- entries do
        assert [%{name: "A model key", connected?: true}] =
                 Template.needs(entry, ctx.site.id, ctx.admin)

        workflow = MishkaAutomation.create_from_template!(entry.key, %{}, opts(ctx))
        assert workflow.draft_problems == []
        {:ok, graph} = workflow.draft |> Document.to_graph() |> Graph.builder()

        assert {entry.key,
                graph
                |> Graph.dump()
                |> Audit.findings(context)
                |> Enum.reject(&(&1.level in [:ok, :note]))} ==
                 {entry.key, []}
      end

      bare = create_site!()
      admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: bare.id)
      assert [%{connected?: false}] = Template.needs(hd(entries), bare.id, admin)
    end

    test "each is tried in the sandbox with its sample and no key, and keeps nothing", ctx do
      # No answer is ready for a page: a try that asked for one would fail.
      for {key, ends} <- [
            {"save_article", {"keep", "saved"}},
            {"meeting_notes", {"keep", "saved"}},
            {"ask_notes", {"find", "nothing"}}
          ] do
        {:ok, entry} = Template.fetch(key, %{site_id: ctx.site.id, actor: ctx.admin})
        workflow = MishkaAutomation.create_from_template!(key, %{}, opts(ctx))
        run = run!(ctx, workflow, entry.sample_input, %{sandbox: true})
        {last, outcome} = ends
        assert {key, run.state, outcome(run, last)} == {key, :succeeded, outcome}
        assert kept(run) == []
      end

      refute_received {:ai_stand_in, _port, _seen}
    end
  end

  test "a webhook added on the Triggers tab starts each with the names of its form, and an address it sends is asked about first",
       ctx do
    for {key, sent, step} <- [
          {"save_article", %{"url" => url()}, "fetch"},
          {"meeting_notes", %{"text" => "We publish on Monday."}, "given"},
          {"ask_notes", %{"question" => "How long does a refund take?"}, "find"}
        ] do
      page!("<html><body></body></html>")
      if key == "meeting_notes", do: answers!(ctx, @meeting)
      workflow = made!(ctx, key)

      trigger =
        MishkaAutomation.add_trigger!(
          %{workflow_id: workflow.id, type: "webhook", settings: %{"verify" => "address"}},
          opts(ctx)
        )

      called =
        build_conn_for_host()
        |> put_req_header("content-type", "application/json")
        |> post(
          "/webhooks/automation/#{trigger.id}/#{trigger.__metadata__.secret}",
          JSON.encode!(sent)
        )

      assert %{"result" => "started"} = json_response(called, 202)
      drain()

      assert [run] =
               Run
               |> Ash.Query.filter(workflow_id == ^workflow.id)
               |> Ash.read!(tenant: ctx.site.id, authorize?: false)

      run = if key == "save_article", do: opens!(ctx, run), else: run
      assert {key, run.state, run.started_by_kind} == {key, :succeeded, :webhook}
      assert outcome(run, step)
    end
  end

  test "a signed webhook the site trusts opens the address it sends without asking", ctx do
    page!("<html><body></body></html>")
    workflow = made!(ctx, "save_article")
    %{trigger: trigger, secret: secret} = trusted_webhook!(ctx, workflow)
    body = JSON.encode!(%{"url" => url()})
    path = "/webhooks/automation/#{trigger.id}/#{trigger.secret_hint}"

    called = build_conn_for_host() |> signed(secret, body) |> post(path, body)
    assert %{"result" => "started"} = json_response(called, 202)
    drain()

    assert [run] = MishkaAutomation.list_runs!(opts(ctx))
    assert {run.state, run.started_by_kind, outcome(run, "fetch")} == {:succeeded, :webhook, "ok"}
  end

  describe "Save an article" do
    test "a page that is not reached keeps no note, and the run says why", ctx do
      stub_net(&Plug.Conn.send_resp(&1, 503, "down"))
      run = ctx |> run!(made!(ctx, "save_article"), %{"url" => url()}) |> last_try!(ctx)

      assert {run.state, outcome(run, "no_words")} == {:succeeded, "ok"}
      assert output(run, "no_words")["message"] =~ "No note was kept."
      assert output(run, "no_words")["message"] =~ "503"
      assert kept(run) == []
      refute_received {:ai_stand_in, _port, _seen}
    end

    test "a page with no words, and one the model refuses or finds empty, keep no note", ctx do
      workflow = made!(ctx, "save_article")
      page!("<html><body><nav>Home</nav></body></html>")
      run = run!(ctx, workflow, %{"url" => url()})
      assert {outcome(run, "facts"), kept(run)} == {nil, []}
      assert output(run, "no_words")["message"] =~ url()

      page!(@page)
      for _model <- 1..2, do: AI.expect_call(ctx.stand_in, :refusal)
      run = run!(ctx, workflow, %{"url" => url()})
      assert {outcome(run, "facts"), kept(run)} == {"refused", []}
      assert output(run, "no_note")["message"] =~ "No note was kept:"

      for _twice <- 1..2, do: answers!(ctx, %{@article | "summary" => ""})
      run = run!(ctx, workflow, %{"url" => url()})
      assert {outcome(run, "facts"), kept(run)} == {"invalid", []}
      assert output(run, "no_note")["message"] =~ "summary"
    end

    test "a note for everyone on the site waits in the Site memory for a person", ctx do
      page!(@page)
      answers!(ctx, @article)
      run = run!(ctx, made!(ctx, "save_article", %{"reach" => "site"}), %{"url" => url()})

      assert [{note, _text}] = kept(run)
      assert note.memory_id == ctx.memory.id
      assert %{to_scope: :site, state: :open} = share_request(note)
    end
  end

  describe "Keep meeting notes" do
    test "a transcript becomes a note of what was decided, what is open and who does what", ctx do
      answers!(ctx, %{@meeting | "questions" => []})
      said = "Lena: we publish on Monday.\nOscar: I tell the shops before Friday."
      run = run!(ctx, made!(ctx, "meeting_notes"), %{"text" => said})

      assert run.state == :succeeded
      assert outcome(run, "file") == nil
      assert [{note, text}] = kept(run)
      assert {note.title, note.tags, note.source} == {@meeting["title"], ["price list"], nil}
      assert text =~ "## Decisions\n\n- The price list is published on Monday."
      assert text =~ "## Who does what\n\n- Oscar: tell the shops before Friday"
      refute text =~ "Open questions", "a list with nothing in it has no heading"

      %{body: asked} = AI.assert_asked(ctx.stand_in)
      assert inspect(asked["messages"]) =~ "I tell the shops before Friday."
    end

    test "a recording picked in Run now is written out, paid by the run, and kept", ctx do
      voice = AIStandIn.start!([{:transcript, "We publish on Monday.", seconds: 60}])

      provider =
        on_provider!(ctx.site,
          actor: ctx.admin,
          kind: "openai",
          base_url: voice.url <> "/v1",
          keys: ["sk-test-voice"]
        )

      voice_model!(ctx.site, provider, price_minute: "0.0045")
      file = media_file!(ctx.site, "planning.wav", recording(60))
      answers!(ctx, @meeting)
      workflow = made!(ctx, "meeting_notes")

      {:ok, view, _html} =
        live(log_in(build_conn_for_host(), ctx.admin), @workflow <> workflow.id)

      render_async(view)
      render_click(view, "run_now", %{})
      assert has_element?(view, "textarea[name='form[input][text]']")
      refute has_element?(view, "[name='form[input][file]']")

      view
      |> element("form[id*=run]")
      |> render_submit(%{"form" => %{"file_id" => file.id, "input" => %{"text" => ""}}})

      drain()
      assert [run] = MishkaAutomation.list_runs!(opts(ctx))
      assert {run.state, run.input["file"]} == {:succeeded, file.id}
      assert output(run, "file")["text"] == "We publish on Monday."
      assert [{%{source: "planning-wav"}, _text}] = kept(run)

      %{body: asked} = AI.assert_asked(ctx.stand_in)
      assert inspect(asked["messages"]) =~ "We publish on Monday."

      assert [%{seconds: 60} = paid] =
               Usage
               |> Ash.Query.filter(run_id == ^run.id and job == "knowledge.transcribe")
               |> Ash.read!(tenant: ctx.site.id, authorize?: false)

      assert Decimal.equal?(paid.cost, Decimal.new("0.0045"))
    end

    test "a recording in the sandbox is not sent to a model", ctx do
      file = media_file!(ctx.site, "planning.wav", recording(2))
      workflow = MishkaAutomation.create_from_template!("meeting_notes", %{}, opts(ctx))
      run = run!(ctx, workflow, %{"file" => file.id}, %{sandbox: true})
      assert {run.state, kept(run)} == {:succeeded, []}
      assert output(run, "file")["text"] =~ "in a real run"
    end

    test "nothing given, a file of another site and a recording with no model keep no note",
         ctx do
      workflow = made!(ctx, "meeting_notes")
      run = run!(ctx, workflow, %{})
      assert output(run, "no_words")["message"] =~ "Send a text or a file"

      theirs = media_file!(create_site!(), "planning.txt", "We publish on Monday.")
      run = run!(ctx, workflow, %{"file" => theirs.id})
      assert output(run, "no_words")["message"] =~ "not in the media library of this site"

      mine = media_file!(ctx.site, "planning.wav", recording(2))
      run = run!(ctx, workflow, %{"file" => mine.id})
      assert output(run, "no_words")["message"] =~ "Set a model for voice notes in Settings"
      assert {run.state, kept(run)} == {:succeeded, []}
      refute_received {:ai_stand_in, _port, _seen}
    end
  end

  describe "Ask your notes" do
    test "with no note, or none that answers, it says so and makes nothing up", ctx do
      workflow = made!(ctx, "ask_notes")
      run = run!(ctx, workflow, %{"question" => "How long does a refund take?"})
      assert output(run, "no_answer")["message"] == "The notes do not answer this."
      refute_received {:ai_stand_in, _port, _seen}

      note!(ctx, title: "Refund policy", text: "Ask the desk for a refund.", actor: ctx.admin)
      index!(ctx.site)
      answers!(ctx, %{"answered" => false, "sentences" => []})
      run = run!(ctx, workflow, %{"question" => "How long does a refund take?"})
      assert {outcome(run, "answer"), run.state} == {"no_answer", :succeeded}
      assert output(run, "no_answer")["message"] == "The notes do not answer this."

      for _model <- 1..2, do: AI.expect_call(ctx.stand_in, :refusal)
      run = run!(ctx, workflow, %{"question" => "How long does a refund take?"})
      assert output(run, "no_words")["message"] =~ "The model refused to answer:"
    end

    test "with a memory picked it reads that one alone", ctx do
      note!(ctx, title: "Refund policy", text: "A refund takes a week.", actor: ctx.admin)
      index!(ctx.site)

      memory =
        KnowledgeMemory
        |> Ash.Query.filter(project_id == ^ctx.project.id)
        |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)

      run =
        run!(ctx, made!(ctx, "ask_notes", %{"memory" => memory.id}), %{
          "question" => "refund week"
        })

      assert outcome(run, "find") == "nothing"
    end
  end
end
