# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.AssistantTabTest do
  @moduledoc """
  The Assistant tab of the workflow builder (#324), on the builder's own page, with a scripted model:
  asked by a site admin and by a master, what an answer says and what a press on it does, and each
  state a site, a page or a person can be in.
  """
  # serve_localhost!/1 caches the master site, and the tab asks from the builder's page.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.EditorSession
  import MishkaAutomation.Test.Spend, only: [budget!: 2, usage!: 2]
  import MishkaCmsCore.Test.Admin
  import MishkaCmsCore.Test.Text

  alias MishkaAutomation.AI.{Assistant, Hooks}
  alias MishkaAutomation.{AssistantMessage, Model, ModelJob, StepRun, StepTypeSwitch}
  alias MishkaAutomation.Spend.AnsweredBefore
  alias MishkaAutomation.Test.{AI, AssistantPage, Memory}
  alias MishkaAutomationWeb.Builder.WorkflowKind
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Install.Extensions
  alias MishkaInstaller.Event.{Event, EventHandler}

  require Ash.Query

  @box "[data-testid=assistant-tab] form"
  @newest "[data-testid=assistant-message][data-role=assistant]:last-of-type"

  setup :serve_localhost!

  setup %{site: site} = ctx do
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    master = create_admin("assistant-master@example.com")
    AdminSite.keep(master, site.id)
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    opts = [actor: admin, tenant: site.id]
    project = create_project!(%{name: "Desk"}, opts)
    stand_in = AI.stand_in!()
    if ctx[:model] != false, do: AI.provider!(stand_in, opts ++ (ctx[:provider] || []))
    on_exit(&AssistantPage.close_all/0)

    ctx = %{admin: admin, master: master, project: project, opts: opts, stand_in: stand_in}
    Map.put(ctx, :workflow, workflow!(ctx, "Weekly posts"))
  end

  defp workflow!(ctx, name) do
    draft = %{
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "wait",
          "group" => "main",
          "type" => "delay",
          "name" => "Wait",
          "settings" => %{"seconds" => 5}
        }
      ]
    }

    create_workflow!(%{name: name, project_id: ctx.project.id, draft: draft}, ctx.opts)
  end

  # The builder of `workflow` as `person` has it open, on its Assistant tab.
  defp tab(person, workflow) do
    {:ok, view, _html} =
      build_conn_for_host() |> log_in(person) |> live(Routes.builder_path(workflow.id))

    render_async(view)
    render_hook(view, "set_rail_tab", %{"tab" => "assistant"})
    render_async(view)
    view
  end

  # A try waits for its run inside the assistant's own step: the queue is worked while it waits.
  defp works_while_it_waits do
    id = "assistant-tab-#{System.unique_integer()}"

    :telemetry.attach(
      id,
      MishkaAutomation.Run.Answer.waiting_event(),
      fn _event, _measured, _meta, _config -> drain() end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)
  end

  defp send!(view, text) do
    view |> form(@box, %{"form" => %{"text" => text}}) |> render_submit()
    settled(view)
  end

  defp asked!(view, text) do
    send!(view, text)
    drain()
    settled(view)
  end

  defp says(ctx, text), do: AI.expect_call(ctx.stand_in, {:text, text})

  defp applies(ctx, ops) do
    AI.expect_call(
      ctx.stand_in,
      {:tool_call, "workflows-apply",
       %{"input" => %{"id" => ctx.workflow.id, "label" => "As asked", "ops" => ops}}}
    )
  end

  defp note(id, name) do
    %{
      "op" => "add_step",
      "group" => "main",
      "type" => "flow.log",
      "id" => id,
      "name" => name,
      "settings" => %{"message" => "Hello"}
    }
  end

  defp steps(workflow), do: Enum.map(session(workflow).document.nodes, & &1.id)

  # What the page's parts with the test id `id` say, as a person reads it.
  defp said(view, id) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=#{id}]")
    |> LazyHTML.text()
    |> unmarked()
    |> String.replace(~r/\s+/, " ")
    |> String.trim()
  end

  defp repo, do: Application.fetch_env!(:mishka_cms_core, :repo)

  defp messages(ctx),
    do: AssistantMessage |> Ash.read!(tenant: ctx.site.id, authorize?: false)

  for who <- [:admin, :master] do
    describe "a #{who}" do
      @describetag who: who

      test "asks, sees what changed, presses it, and takes it back", ctx do
        view = tab(ctx[ctx.who], ctx.workflow)
        assert said(view, "assistant-head") =~ "works on this workflow"
        assert has_element?(view, "[data-testid=assistant-empty]")
        assert said(view, "assistant-revisions") =~ "0 revisions"
        applies(ctx, [note("first", "Say hello"), note("second", "Say bye")])
        says(ctx, "It now says **hello** and `bye`.")
        send!(view, "Say hello and bye.")
        assert has_element?(view, "#{@newest}[data-state=working]")
        assert has_element?(view, "[data-testid=assistant-stop]")
        refute has_element?(view, @box), "one answer at a time"

        drain()
        settled(view)
        assert has_element?(view, "#{@newest}[data-state=done]", "It now says hello and bye.")
        assert said(view, "assistant-changed") =~ ~s(Added the step "Say hello" to "Main".)
        assert said(view, "assistant-next") =~ "Look at it on the canvas"
        assert said(view, "assistant-changed") =~ ~r/r1 .*2 changes/
        assert said(view, "assistant-revisions") =~ "1 revision"
        assert steps(ctx.workflow) == ["trigger", "wait", "first", "second"]

        view
        |> element("[data-testid=assistant-changed] li:nth-child(2) button")
        |> render_click()

        assert has_element?(view, "[data-testid=assistant-about]", "Say bye")

        view |> element("[data-testid=assistant-undo]") |> render_click()
        assert steps(ctx.workflow) == ["trigger", "wait"]
        assert has_element?(view, "[data-testid=assistant-undone]")
        refute has_element?(view, "[data-testid=assistant-undo]")

        AssistantPage.close_all()
        view = tab(ctx[ctx.who], ctx.workflow)
        assert has_element?(view, "[data-testid=assistant-changed]", "Taken back")
        refute has_element?(view, "[data-testid=assistant-tab]", "Applied to the draft")
      end

      test "asks for a try with one press, and reads what each step did", ctx do
        works_while_it_waits()
        view = tab(ctx[ctx.who], ctx.workflow)

        applies(ctx, [note("first", "Say hello"), %{"op" => "remove_step", "step" => "wait"}])
        says(ctx, "It says hello.")
        asked!(view, "Say hello.")
        refute has_element?(view, "[data-testid=assistant-trial]")

        AI.expect_call(
          ctx.stand_in,
          {:tool_call, "workflows-try", %{"input" => %{"id" => ctx.workflow.id}}}
        )

        says(ctx, "It worked.")
        view |> element("[data-testid=assistant-try]") |> render_click()
        settled(view)
        assert has_element?(view, "#{@newest}[data-state=working]")
        refute has_element?(view, "[data-testid=builder-preview-window]")

        drain()
        settled(view)
        assert has_element?(view, "#{@newest}[data-state=done]", "It worked.")
        assert has_element?(view, "[data-testid=assistant-trial][data-state=succeeded]")

        assert has_element?(
                 view,
                 "[data-testid=assistant-trial-step][data-state=done]",
                 "Say hello"
               )

        run = messages(ctx) |> Enum.find_value(& &1.trial)

        assert has_element?(
                 view,
                 ~s|[data-testid=assistant-trial-run][href="#{Routes.run_path(run["run_id"])}"]:not([data-phx-link])|
               )
      end

      test "reads the question back as a question, and answers it in its own box", ctx do
        view = tab(ctx[ctx.who], ctx.workflow)
        says(ctx, "Two channels could take it. Which one do you mean?")
        asked!(view, "Tell the team.")

        assert has_element?(view, "#{@newest}[data-state=asks] form label", "Your answer")
        assert said(view, "assistant-message") != ""
        refute has_element?(view, "[data-testid=assistant-changed]")

        applies(ctx, [note("tell", "Tell the team")])
        says(ctx, "It tells the team by e-mail now.")
        asked!(view, "By e-mail.")
        assert has_element?(view, "#{@newest}[data-state=done]")
        refute has_element?(view, "[data-state=asks] form"), "an answered question has no box"
        assert has_element?(view, "#{@box} label", "Ask for a change")
      end

      @tag model: false
      test "on a site with no model reads why, and where one is set", ctx do
        view = tab(ctx[ctx.who], ctx.workflow)
        assert said(view, "assistant-missing") =~ "The site has no model for the assistant"

        assert has_element?(
                 view,
                 ~s([data-testid=assistant-missing] a[href*="settings?section=models"])
               )

        refute has_element?(view, @box)
      end
    end
  end

  test "an answer names what waits for the person, each line on its part", ctx do
    view = tab(ctx.admin, ctx.workflow)

    applies(ctx, [
      %{"op" => "add_step", "group" => "main", "type" => "http", "id" => "get", "name" => "Get"}
    ])

    says(ctx, "It fetches a page now.")
    asked!(view, "Fetch a page.")

    assert has_element?(view, "[data-testid=assistant-to-do][data-holds=true] button")

    view
    |> element("[data-testid=assistant-to-do][data-holds=true] li:first-child button")
    |> render_click()

    assert has_element?(view, "[data-testid=assistant-about]", "Get")

    render_hook(view, "set_rail_tab", %{"tab" => "audit"})
    refute has_element?(view, "[data-testid=assistant-tab]")
  end

  test "a workflow that starts by itself is told to wait for a person, with the way to change it",
       ctx do
    applies(ctx, [
      %{
        "op" => "set_trigger",
        "type" => "schedule",
        "settings" => %{"cron" => "0 9 * * 1"}
      },
      %{
        "op" => "add_step",
        "group" => "main",
        "type" => "http",
        "id" => "send",
        "name" => "Send it on",
        "settings" => %{"method" => "POST", "url" => "https://example.com"}
      }
    ])

    says(ctx, "It runs every Monday.")
    view = tab(ctx.admin, ctx.workflow)
    asked!(view, "Run it every Monday at nine.")
    assert said(view, "assistant-to-do") =~ ~s(Each run waits for a person at "Send it on")
    assert said(view, "assistant-to-do") =~ "Trust tab"
  end

  test "an answer that was refused says what it tried and why it is not there", ctx do
    view = tab(ctx.admin, ctx.workflow)
    applies(ctx, [%{"op" => "remove_step", "step" => "nobody"}])
    says(ctx, "That step is gone.")
    asked!(view, "Remove the last step.")

    tried = said(view, "assistant-tried")
    assert tried =~ "What it could not do, and why"
    refute has_element?(view, "[data-testid=assistant-changed]")

    # It ended with nothing done, and says who it was all the same.
    assert has_element?(view, "#{@newest}[data-state=stopped] [data-testid=assistant-by-model]")
  end

  test "Undo says how many later changes go with it, and Keep them leaves the draft", ctx do
    view = tab(ctx.admin, ctx.workflow)
    applies(ctx, [note("first", "Say hello")])
    says(ctx, "It says hello.")
    asked!(view, "Say hello.")

    {:ok, _session} =
      DocumentSession.apply_op(
        session(ctx.workflow).token,
        %{"kind" => "rename", "id" => "wait", "label" => "Pause"},
        actor: ctx.admin,
        params: %{"id" => ctx.workflow.id}
      )

    settled(view)
    view |> element("[data-testid=assistant-undo]") |> render_click()
    assert said(view, "assistant-undo-sure") =~ "One change was made after this one"
    assert steps(ctx.workflow) == ["trigger", "wait", "first"]

    view |> element("[data-testid=assistant-undo-sure] button", "Keep them") |> render_click()
    refute has_element?(view, "[data-testid=assistant-undo-sure]")
    assert steps(ctx.workflow) == ["trigger", "wait", "first"]

    view |> element("[data-testid=assistant-undo]") |> render_click()

    view
    |> element("[data-testid=assistant-undo-sure] button", "Take them back")
    |> render_click()

    assert steps(ctx.workflow) == ["trigger", "wait"]
  end

  test "Stop ends the answer that works, and the box is there again", ctx do
    view = tab(ctx.admin, ctx.workflow)
    send!(view, "Say hello.")
    view |> element("[data-testid=assistant-stop]") |> render_click()
    drain()
    settled(view)
    assert has_element?(view, "#{@newest}[data-state=stopped]")
    assert said(view, "assistant-tried") =~ "A person stopped it"
    # No model was asked yet, so it has its time alone.
    assert said(view, "assistant-by-time") =~ ~r/\d\d:\d\d/
    refute has_element?(view, "[data-testid=assistant-by-model]")
    assert has_element?(view, @box)
  end

  test "what the model writes is shown as it writes, with a line for each thing it does", ctx do
    view = tab(ctx.admin, ctx.workflow)
    send!(view, "Say hello.")
    %{run_id: run_id} = Enum.find(messages(ctx), &(&1.state == :working))

    Phoenix.PubSub.broadcast(
      MishkaCmsCore.PubSub,
      MishkaAutomation.Topics.agent(run_id),
      {:agent_text, %{step_id: "assistant", visit: 1, turn: 1, text: "I add a step"}}
    )

    settled(view)
    assert has_element?(view, @newest, "I add a step")
    refute has_element?(view, "[data-testid=assistant-slow]")

    Phoenix.LiveView.send_update(view.pid, MishkaAutomationWeb.AI.AssistantTab,
      id: "pb-kind-rail-assistant",
      slow: run_id
    )

    settled(view)
    assert said(view, "assistant-slow") =~ "ends by itself after 3 minutes"

    applies(ctx, [note("first", "Say hello")])
    says(ctx, "It says hello.")
    drain()
    settled(view)
    refute has_element?(view, "[data-testid=assistant-slow]")
    assert has_element?(view, "#{@newest}[data-state=done]")
  end

  test "a message is about the step chosen on the canvas, or the whole workflow by a press",
       ctx do
    view = tab(ctx.admin, ctx.workflow)
    render_hook(view, "select", %{"type" => "node", "id" => "wait"})
    assert said(view, "assistant-about") =~ ~s(About "Wait")
    says(ctx, "It waits five seconds.")
    asked!(view, "What does this step do?")

    assert %{about: %{"step" => "wait", "name" => "Wait"}} =
             Enum.find(messages(ctx), &(&1.role == :person))

    %{body: body} = AI.assert_asked(ctx.stand_in)
    assert inspect(body) =~ "Wait (wait)"
    assert has_element?(view, "[data-role=person]", ~s(About))

    view |> element("#assistant-whole") |> render_click()
    refute has_element?(view, "[data-testid=assistant-about]")
  end

  test "a refused message stays in the box with its reason under it", ctx do
    view = tab(ctx.admin, ctx.workflow)
    send!(view, "   ")
    assert has_element?(view, @box, "Write what you want first.")
    assert messages(ctx) == []
  end

  @tag provider: [prices: %{"stand-in-small" => {"0", "10000"}}], capture_log: true
  test "a budget that is spent says so, with the way to it", ctx do
    budget!(ctx.site, cap: 20)
    usage!(ctx.site, cost: "19.99")
    view = tab(ctx.admin, ctx.workflow)
    asked!(view, "Say hello.")
    render_async(view)
    assert has_element?(view, "#{@newest}[data-state=failed]")

    assert has_element?(
             view,
             ~s|[data-testid=assistant-budget][href*="trust?budget="]:not([data-phx-link])|
           )
  end

  @tag provider: [prices: %{"stand-in-small" => {"0", "10000"}}], capture_log: true
  test "the way to the budget is there in another language, and for an answer from before", ctx do
    was = Application.fetch_env!(:gettext, :default_locale)
    Application.put_env(:gettext, :default_locale, "de")
    on_exit(fn -> Application.put_env(:gettext, :default_locale, was) end)

    budget = budget!(ctx.site, cap: 20)
    usage!(ctx.site, cost: "19.99")
    view = tab(ctx.admin, ctx.workflow)
    asked!(view, "Say hello.")
    render_async(view)
    answer = ctx |> messages() |> Enum.find(&(&1.role == :assistant))
    assert %{state: :failed, note: "[de] " <> _said} = answer
    link = ~s|[data-testid=assistant-budget][href*="budget=#{budget.id}"]:not([data-phx-link])|
    assert has_element?(view, link)

    # Its row as one from before it kept what stopped its call, with the sentence of an English site.
    StepRun
    |> Ash.Query.filter(run_id == ^answer.run_id)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
    |> Ecto.Changeset.change(call_stopped_by: nil)
    |> repo().update!()

    refute ctx.admin |> tab(ctx.workflow) |> has_element?(link)

    answer
    |> Ecto.Changeset.change(note: String.replace(answer.note, "[de] ", ""))
    |> repo().update!()

    Application.put_env(:gettext, :default_locale, was)
    assert ctx.admin |> tab(ctx.workflow) |> has_element?(link)
  end

  @tag capture_log: true
  test "a provider that fails says so, and asking again is one press away", ctx do
    view = tab(ctx.admin, ctx.workflow)
    # Nothing is scripted, so the provider answers 500.
    asked!(view, "Say hello.")
    assert has_element?(view, "#{@newest}[data-state=failed]")
    assert said(view, "assistant-next") =~ "ask again later"
    assert has_element?(view, @box)
  end

  test "a site that turned the Agent step off says so", ctx do
    StepTypeSwitch
    |> Ash.Changeset.for_create(:turn_off, %{key: "ai.agent", reason: "Not now"},
      actor: ctx.master,
      tenant: ctx.site.id
    )
    |> Ash.create!()

    view = tab(ctx.admin, ctx.workflow)
    assert said(view, "assistant-missing") =~ "turned off on this site"
    assert has_element?(view, ~s([data-testid=assistant-missing] a[href$="steps/ai.agent"]))
  end

  test "a second tab that takes the draft in the middle is the reason that is told, and it can be asked again there",
       ctx do
    view = tab(ctx.admin, ctx.workflow)
    applies(ctx, [note("first", "Say hello")])
    says(ctx, "I could not change it.")
    send!(view, "Say hello.")
    second = tab(ctx.admin, ctx.workflow)
    settled(view)
    assert has_element?(view, "#pb-kind-watching")
    drain()
    settled(view)
    settled(second)

    for page <- [view, second],
        do: assert(said(page, "assistant-tried") =~ "in another tab")

    _first = AI.assert_asked(ctx.stand_in)
    told = JSON.encode!(AI.assert_asked(ctx.stand_in).body)
    assert told =~ "in another tab"
    refute told =~ "may not do this"

    # The tab that only watches can't ask; the one that edits asks the same again with one press.
    refute has_element?(view, "[data-testid=assistant-ask-again]")
    applies(ctx, [note("first", "Say hello")])
    says(ctx, "It says hello.")
    second |> element("[data-testid=assistant-ask-again]") |> render_click()
    drain()
    settled(second)
    assert said(second, "assistant-changed") =~ ~s(Added the step "Say hello" to "Main".)
    refute has_element?(second, "[data-testid=assistant-ask-again]")
    assert Enum.count(messages(ctx), &(&1.role == :person and &1.text == "Say hello.")) == 2
  end

  test "a starter for a workflow is written after what stands in the box, and sends nothing",
       ctx do
    view = tab(ctx.admin, ctx.workflow)

    for starter <- ["Explain this workflow", "Tell me when it fails"],
        do: assert(has_element?(view, "[data-testid=assistant-chip]", starter))

    view |> form(@box, %{"form" => %{"text" => "It posts to the blog."}}) |> render_change()

    view
    |> element("[data-testid=assistant-chip]", "Add an approval before it sends")
    |> render_click()

    text = "It posts to the blog. Add an approval before it sends"
    assert has_element?(view, "[data-testid=assistant-box]", text)
    assert messages(ctx) == []
  end

  test "the box counts near the longest message, and says what is too much with nothing cut",
       ctx do
    view = tab(ctx.admin, ctx.workflow)
    room = "[data-testid=assistant-room]"
    types = fn text -> view |> form(@box, %{"form" => %{"text" => text}}) |> render_change() end

    types.(String.duplicate("a", 3_599))
    refute has_element?(view, room)
    types.(String.duplicate("a", 3_600))
    assert view |> element(room) |> render() |> unmarked() =~ "3,600 of 4,000 letters"

    long = String.duplicate("a", 4_050) <> " the end"
    types.(long)
    assert view |> element(room) |> render() |> unmarked() =~ "58 are too many"
    assert has_element?(view, "[data-testid=assistant-box]", "the end")

    # Sent as it is, it is refused under the box and still there.
    view |> form(@box, %{"form" => %{"text" => long}}) |> render_submit()
    assert has_element?(view, "[data-testid=assistant-box]", "the end")
    assert messages(ctx) == []
    refute_received {:ai_stand_in, _port, _seen}
  end

  describe "one workflow in two tabs of one person" do
    setup ctx do
      first = tab(ctx.admin, ctx.workflow)
      second = tab(ctx.admin, ctx.workflow)
      settled(first)
      %{first: first, second: second}
    end

    test "the box goes with the draft at once, to the tab that takes it and back", ctx do
      %{first: first, second: second} = ctx
      assert only_box?(second, first)

      first |> element("[phx-click=claim_hold]") |> render_click()
      settled(second)
      assert only_box?(settled(first), second)
      assert held(second) =~ ~r/another (tab|page)/i

      second |> element("[phx-click=claim_hold]") |> render_click()
      settled(first)
      assert only_box?(settled(second), first)
      assert held(first) =~ ~r/another (tab|page)/i
    end

    test "the tab that watches is refused in a sentence before a model is asked", ctx do
      %{first: first} = ctx
      document = document(ctx.workflow)

      # What a browser may still send from a box drawn before the draft went.
      assert {:error, sentence} =
               in_page(first, fn -> Assistant.ask(document, "Say hello.", ctx.admin) end)

      assert sentence =~ "in another tab. Press Edit here"

      assert {:error, ^sentence} =
               in_page(first, fn ->
                 wish = %{text: "Fix this.", node_id: "wait", reason: :audit}
                 Hooks.AssistantTab.take(session(ctx.workflow), wish, ctx.admin)
               end)

      drain()
      assert messages(ctx) == []
      refute_received {:ai_stand_in, _port, _seen}
    end

    test "the kept sentence of Describe it waits for the tab that holds the draft", ctx do
      document = document(ctx.workflow)
      subject = %{kind: document.kind, id: document.id, site_id: ctx.site.id}
      {:ok, _said} = AssistantMessage.said(subject, ctx.admin.id, %{text: "Say hello."})

      assert {:error, sentence} =
               in_page(ctx.first, fn -> Assistant.ask_kept(document, ctx.admin) end)

      assert sentence =~ "in another tab"
      assert [%{role: :person}] = messages(ctx)
    end
  end

  defp only_box?(editing, watching) do
    has_element?(editing, @box) and not has_element?(editing, "[data-testid=assistant-held]") and
      not has_element?(watching, @box) and
      has_element?(watching, "[data-testid=assistant-held]")
  end

  defp held(view), do: view |> element("[data-testid=assistant-held]") |> render()

  defp document(workflow) do
    session = session(workflow)
    %{kind: session.section, id: workflow.id, token: session.token}
  end

  # Runs `call` in the process of the page `view`, as an event of its own does.
  defp in_page(view, call) do
    test = self()
    ref = make_ref()

    :sys.replace_state(view.pid, fn state ->
      send(test, {ref, call.()})
      state
    end)

    assert_received {^ref, answer}
    answer
  end

  test "somebody else who takes the draft over in the middle is named", ctx do
    view = tab(ctx.admin, ctx.workflow)
    applies(ctx, [note("first", "Say hello")])
    says(ctx, "I could not change it.")
    send!(view, "Say hello.")
    ref = Process.monitor(view.pid)
    GenServer.stop(view.pid)
    assert_receive {:DOWN, ^ref, _, _, _}
    other = tab(ctx.master, ctx.workflow)
    drain()
    settled(other)

    assert said(other, "assistant-tried") =~ "edits this workflow now"
    assert said(other, "assistant-tried") =~ "no question of rights"
  end

  test "a wish it may not do on a draft with steps never asks what the workflow should do first",
       ctx do
    view = tab(ctx.admin, ctx.workflow)
    says(ctx, "I can't publish it: a person does that, with Publish at the top.")
    asked!(view, "Publish it now.")
    assert said(view, "assistant-next") =~ "The draft is as it was."
    refute said(view, "assistant-next") =~ "What should the workflow do first"
  end

  describe "the line under an answer" do
    @tag provider: [prices: %{"stand-in-small" => {"1000", "1000"}}]
    test "says which model wrote it, when and what it cost, and stays when the job gets another",
         ctx do
      view = tab(ctx.admin, ctx.workflow)
      applies(ctx, [note("first", "Say hello")])
      says(ctx, "It says hello first now.")
      asked!(view, "Say hello first.")

      assert said(view, "assistant-by-model") == named(ctx, "stand-in-small")
      assert said(view, "assistant-by-time") =~ ~r/^\d\d:\d\d$/
      assert said(view, "assistant-by-cost") =~ ~r/^\$\d/
      assert said(view, "assistant-by-details") =~ "2 calls to a model"
      assert said(view, "assistant-by-details") =~ "1 use of a tool"

      # What it changed has its own row, and the cost stands once.
      assert said(view, "assistant-changed") =~ "1 change"
      refute said(view, "assistant-changed") =~ "$"

      repo().update_all(ModelJob, set: [model_id: model(ctx, "stand-in-large").id])

      assert ctx.admin |> tab(ctx.workflow) |> said("assistant-by-model") ==
               named(ctx, "stand-in-small")
    end

    test "names the fallback model that answered", ctx do
      view = tab(ctx.admin, ctx.workflow)
      AI.expect_call(ctx.stand_in, :refusal)
      says(ctx, "It waits five seconds.")
      asked!(view, "What does it do?")

      assert said(view, "assistant-by-model") == named(ctx, "stand-in-large")
      refute has_element?(view, "[data-testid=assistant-by-more]")
    end

    test "names the last of two models that answered, and counts the other", ctx do
      view = tab(ctx.admin, ctx.workflow)
      applies(ctx, [note("first", "Say hello")])
      AI.expect_call(ctx.stand_in, :refusal)
      says(ctx, "It says hello first now.")
      asked!(view, "Say hello first.")

      assert said(view, "assistant-by-model") == named(ctx, "stand-in-large")
      assert said(view, "assistant-by-more") == "+1"
      assert said(view, "assistant-by-details") =~ "stand-in-small"
    end

    @tag capture_log: true
    test "says the model of an answer that could not finish", ctx do
      view = tab(ctx.admin, ctx.workflow)
      applies(ctx, [note("first", "Say hello")])
      # Nothing more is scripted, so the provider answers 500.
      asked!(view, "Say hello first.")

      assert has_element?(view, "#{@newest}[data-state=failed]")
      assert said(view, "assistant-by-model") == named(ctx, "stand-in-small")
    end

    test "says of an old answer what is known, and is filled once from what its run still has",
         ctx do
      view = tab(ctx.admin, ctx.workflow)
      says(ctx, "It waits five seconds.")
      asked!(view, "What does it do?")
      said!(ctx, %{kind: WorkflowKind.key(), id: ctx.workflow.id, person: ctx.admin}, "And then?")

      answers = Ash.Query.filter(AssistantMessage, role == :assistant)

      [%{run_id: "" <> _kept}, _no_run] =
        before =
        Ash.read!(answers, tenant: ctx.site.id, authorize?: false)
        |> Enum.sort_by(&is_nil(&1.run_id))

      repo().update_all(AssistantMessage, set: [answered_by: %{}, ended_at: nil])
      old = tab(ctx.admin, ctx.workflow)
      refute has_element?(old, "[data-testid=assistant-by-model]")
      assert has_element?(old, "[data-testid=assistant-by-time]")

      for _twice <- 1..2, do: repo().query!(AnsweredBefore.up())

      [filled, bare] = Enum.map(before, &Ash.reload!(&1, tenant: ctx.site.id, authorize?: false))
      assert filled.ended_at == hd(before).ended_at
      assert filled.answered_by["models"] == hd(before).answered_by["models"]
      assert filled.answered_by["tokens_in"] == hd(before).answered_by["tokens_in"]
      assert filled.answered_by["ms"] == hd(before).answered_by["ms"]
      assert %{ended_at: nil, answered_by: %{} = nothing} = bare
      assert nothing == %{}
    end

    test "is read with the talk, with no query for each answer", ctx do
      page = %{kind: WorkflowKind.key(), id: ctx.workflow.id, person: ctx.admin}
      said!(ctx, page, "Wish 1")
      by = %{"models" => [%{"id" => "stand-in-small", "name" => "Small"}], "unpriced" => 1}
      open = fn -> tab(ctx.admin, ctx.workflow) end
      _warm = open.()

      repo().update_all(AssistantMessage, set: [answered_by: by, ended_at: DateTime.utc_now()])
      {_view, one} = Memory.queries_anywhere(open)

      for n <- 2..9, do: said!(ctx, page, "Wish #{n}")
      repo().update_all(AssistantMessage, set: [answered_by: by, ended_at: DateTime.utc_now()])
      {view, nine} = Memory.queries_anywhere(open)

      assert has_element?(view, "[data-testid=assistant-by-model]")
      assert Enum.frequencies(nine) == Enum.frequencies(one)
    end
  end

  defp model(ctx, model_id) do
    Model
    |> Ash.Query.filter(model_id == ^model_id)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  defp named(ctx, model_id), do: model(ctx, model_id).name

  test "Improve it with the assistant opens the talk about that step", ctx do
    write = %{
      "id" => "write",
      "group" => "main",
      "type" => "ai.generate",
      "name" => "Write it",
      "settings" => %{"prompt" => "Write a line."}
    }

    draft = Map.update!(ctx.workflow.draft, "steps", &(&1 ++ [write]))

    workflow =
      create_workflow!(%{name: "Lines", project_id: ctx.project.id, draft: draft}, ctx.opts)

    {:ok, view, _html} =
      build_conn_for_host()
      |> log_in(ctx.admin)
      |> live(Routes.builder_path(workflow.id, step: "write"))

    render_async(view)
    view |> element("#step-ask-assistant") |> render_click()
    render_async(view)
    assert has_element?(view, "[data-testid=assistant-about]", "Write it")
    assert has_element?(view, @box)

    says(ctx, "Which tone do you want?")
    asked!(view, "Make the prompt better.")
    assert JSON.encode!(AI.assert_asked(ctx.stand_in).body) =~ "Write it (write)"
  end

  test "with its plugin off the tab says that no assistant is here", ctx do
    hook = MishkaAutomation.AI.Hooks.AssistantTab
    record = Event.get(:name, hook)
    {:ok, _removed} = Event.unregister(:name, hook, false)

    on_exit(fn ->
      {:ok, _back} = Event.write(Map.from_struct(record))
      :ok = EventHandler.do_compile("builder:rails", :start, false)
    end)

    {:ok, view, _html} =
      build_conn_for_host() |> log_in(ctx.admin) |> live(Routes.builder_path(ctx.workflow.id))

    render_async(view)
    render_hook(view, "set_rail_tab", %{"tab" => "assistant"})
    refute has_element?(view, "[data-testid=assistant-tab]")
    assert has_element?(view, "#pb-kind-assistant")
  end

  test "a page closed in the middle leaves an answer that says so, read on the next page", ctx do
    view = tab(ctx.admin, ctx.workflow)
    applies(ctx, [note("first", "Say hello")])
    says(ctx, "I could not change it.")
    send!(view, "Say hello.")
    ref = Process.monitor(view.pid)
    GenServer.stop(view.pid)
    assert_receive {:DOWN, ^ref, _, _, _}
    drain()

    again = tab(ctx.admin, ctx.workflow)
    assert said(again, "assistant-tried") =~ "What it could not do, and why"
    assert said(again, "assistant-tried") =~ "The page this was asked on was closed"

    _first = AI.assert_asked(ctx.stand_in)
    told = JSON.encode!(AI.assert_asked(ctx.stand_in).body)
    assert told =~ "The page this was asked on was closed"
    refute told =~ "may not do this"
    refute has_element?(again, "[data-testid=assistant-changed]")
    assert has_element?(again, @box)
  end

  test "a page loaded again in the middle keeps the wish, and one press asks it again", ctx do
    view = tab(ctx.admin, ctx.workflow)

    AI.expect_call(
      ctx.stand_in,
      {:tool_call, "workflows-read_graph", %{"input" => %{"id" => ctx.workflow.id}}}
    )

    says(ctx, "I can't open the draft.")
    send!(view, "Say hello.")
    ref = Process.monitor(view.pid)
    GenServer.stop(view.pid)
    assert_receive {:DOWN, ^ref, _, _, _}
    again = tab(ctx.admin, ctx.workflow)
    drain()
    settled(again)

    assert has_element?(again, "#{@newest}[data-state=stopped]")
    assert said(again, "assistant-tried") =~ "This page was loaded again"
    assert said(again, "assistant-next") =~ "Nothing was changed. Ask it again"
    refute said(again, "assistant-next") =~ "What should the workflow do first"

    applies(ctx, [note("first", "Say hello")])
    says(ctx, "It says hello.")
    again |> element("[data-testid=assistant-ask-again]") |> render_click()
    drain()
    settled(again)
    assert said(again, "assistant-changed") =~ ~s(Added the step "Say hello" to "Main".)
  end

  test "a second person sees the talk and the work live, with who asked, and no box", ctx do
    first = tab(ctx.admin, ctx.workflow)
    second = tab(ctx.master, ctx.workflow)
    assert has_element?(second, "[data-testid=assistant-held]")
    refute has_element?(second, @box)

    applies(ctx, [note("first", "Say hello")])
    says(ctx, "It says hello.")
    asked!(first, "Say hello.")
    settled(second)
    assert has_element?(second, "[data-role=person]", "Say hello.")
    refute has_element?(second, "[data-role=person]", "You")
    assert has_element?(second, "#{@newest}[data-state=done]")
    refute has_element?(second, "[data-testid=assistant-undo]")
  end

  test "the talk is read 20 at a time, and cleared for everyone after a question", ctx do
    for n <- 1..12 do
      page = %{kind: WorkflowKind.key(), id: ctx.workflow.id, person: ctx.admin}
      said!(ctx, page, "Wish #{n}")
    end

    view = tab(ctx.admin, ctx.workflow)
    refute has_element?(view, "[data-role=person]", ~r/Wish 1$/)
    view |> element("[data-testid=assistant-earlier]") |> render_click()
    render_async(view)
    assert has_element?(view, "[data-role=person]", ~r/Wish 1$/)
    refute has_element?(view, "[data-testid=assistant-earlier]")

    view |> element("[data-testid=assistant-clear]") |> render_click()
    assert said(view, "assistant-clear-sure") =~ "for everyone"

    view
    |> element("[data-testid=assistant-clear-sure] button", "Clear the talk")
    |> render_click()

    settled(view)
    refute has_element?(view, "[data-testid=assistant-message]")
    assert messages(ctx) == []
  end

  defp said!(ctx, page, text) do
    about = %{document_kind: page.kind, document_id: page.id, person_id: page.person.id}
    opts = [tenant: ctx.site.id, authorize?: false]

    AssistantMessage
    |> Ash.Changeset.for_create(:say, Map.put(about, :text, text), opts)
    |> Ash.create!()

    AssistantMessage
    |> Ash.Changeset.for_create(:answer, Map.merge(about, %{state: :failed, note: "No."}), opts)
    |> Ash.create!()
  end

  test "a person who may not change the workflow reads that instead of the talk", ctx do
    said!(
      ctx,
      %{kind: WorkflowKind.key(), id: ctx.workflow.id, person: ctx.admin},
      "Secret plans"
    )

    viewer =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"], site_id: ctx.site.id)

    assert {:error, sentence} =
             Assistant.talk(%{kind: WorkflowKind.key(), id: ctx.workflow.id}, viewer)

    assert sentence =~ "not one you may change"
  end
end
