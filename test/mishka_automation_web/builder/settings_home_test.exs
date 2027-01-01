# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.SettingsHomeTest do
  @moduledoc """
  What a workflow's Settings tab saves has one home, the workflow: the builder open in another
  window follows how it runs and how long a run may take at once, and the next change of a step
  there never puts back what its page read when it opened. The Setup of an event that waits for an
  answer asks for what is picked, as it is picked.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.EditorSession
  import MishkaCmsCore.Test.Admin
  import MishkaCmsCore.Test.Text

  alias MishkaAutomation.Test.AnswerDesk
  alias MishkaAutomation.Workflow
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState

  @page "cms_core:page:before_create"
  @durable "A durable workflow cannot answer"

  setup :serve_localhost!

  setup %{site: site} do
    AnswerDesk.memory!(site.id)
    master = create_admin("settings-home@example.com")
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!(%{name: "Ops"}, actor: master, tenant: site.id)

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{
      people: %{master: master, admin: admin},
      project: project,
      workflow: workflow!(site, project, master, %{"event" => @page})
    }
  end

  defp workflow!(site, project, master, settings) do
    draft =
      ""
      |> AnswerDesk.draft(
        %{},
        [
          AnswerDesk.step("look", "http", %{"url" => "https://a.example/one"}),
          AnswerDesk.step("yes", "flow.answer", %{"values" => %{"allow" => "yes"}})
        ],
        [%{"from" => "look", "to" => "yes"}]
      )
      |> Map.put("triggers", [%{"type" => "event", "settings" => settings}])
      |> Map.delete("limits")

    create_workflow!(%{name: "Banned words", project_id: project.id, draft: draft},
      actor: master,
      tenant: site.id
    )
  end

  defp stored(%{workflow: workflow}),
    do: Ash.get!(Workflow, workflow.id, action: :read_any, authorize?: false)

  defp build(ctx, who, step) do
    {:ok, view, _html} =
      build_conn_for_host()
      |> log_in(ctx.people[who])
      |> live(Routes.builder_path(ctx.workflow.id, step: step))

    render_async(view)
    view
  end

  # The Settings tab in a window of its own, with `people` picked as who answers its cards.
  defp set(ctx, who, values, people \\ []) do
    {:ok, view, _html} =
      build_conn_for_host()
      |> log_in(ctx.people[who])
      |> live("/admin/dashboard/automation/workflows/#{ctx.workflow.id}?tab=settings")

    for person <- people do
      view
      |> element("[id^=multi-select-workflow-settings][id$=-answered_by]")
      |> render_hook("relation_toggle", %{
        "filter" => "answered_by",
        "id" => person.id,
        "label" => to_string(person.email)
      })
    end

    view |> form("[id^=workflow-settings] form") |> render_submit(%{"form" => values})
  end

  defp audit(view) do
    render_hook(view, "set_rail_tab", %{"tab" => "audit"})
    view |> render() |> unmarked()
  end

  defp typed(view, form, settings, field) do
    view
    |> form(form, %{"form" => %{"settings" => settings}})
    |> render_change(%{"_target" => ["form", "settings", field]})
  end

  for who <- [:master, :admin] do
    test "how it runs, set while the builder is open, holds there at once and after a step is changed (#{who})",
         ctx do
      view = build(ctx, unquote(who), "look")
      assert audit(view) =~ @durable

      set(ctx, unquote(who), %{"run_mode" => "memory"})
      refute audit(view) =~ @durable

      render_hook(view, "set_rail_tab", %{"tab" => "inspector"})
      typed(view, "form[id^=step-setup-look]", %{"url" => "https://a.example/two"}, "url")
      :ok = written!(ctx.workflow)

      assert %{run_mode: :memory, draft: %{"steps" => [look | _]}} = stored(ctx)
      assert look["settings"]["url"] == "https://a.example/two"
      refute audit(view) =~ @durable
    end
  end

  test "the run limit set there shows beside the trigger, and only one typed here changes it",
       ctx do
    view = build(ctx, :admin, "trigger")
    :ok = DocumentSession.subscribe(session(ctx.workflow).token)

    set(ctx, :admin, %{"max_run_seconds" => "3600"})
    assert_receive {:builder_session, _token, {:op_applied, _kind}}
    :ok = written!(ctx.workflow)

    limit = "[data-testid=trigger-run-limit] [name='form[max_run_seconds]']"
    render(view)
    assert has_element?(view, limit <> "[value='3600']")
    assert stored(ctx).max_run_seconds == 3600

    view
    |> form("[data-testid=trigger-run-limit] form", %{"form" => %{"max_run_seconds" => "60"}})
    |> render_change(%{"_target" => ["form", "max_run_seconds"]})

    :ok = written!(ctx.workflow)
    assert stored(ctx).max_run_seconds == 60
  end

  describe "who answers its cards, set there while the builder is open" do
    setup ctx do
      ann =
        create_user_with_permissions!(["admin:dashboard:automation:decision"],
          site_id: ctx.site.id,
          email: "ann.one@site.test"
        )

      ask = %{
        "id" => "ask",
        "group" => "main",
        "type" => "approval",
        "name" => "Ask",
        "settings" => %{"prompt" => "Go?"}
      }

      draft = %{
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "main", "name" => "Main"}],
        "steps" => [ask]
      }

      workflow =
        create_workflow!(%{name: "Asks", project_id: ctx.project.id, draft: draft},
          actor: ctx.people.master,
          tenant: ctx.site.id
        )

      %{ctx | workflow: workflow} |> Map.put(:ann, ann)
    end

    defp line(view, step),
      do: view |> element("#pb-graph-node-#{step} [data-testid=automation-step]") |> render()

    defp newer?(view), do: has_element?(view, "[data-testid=builder-newer-draft]")

    # The people picked in the Settings tab, and the open session once it holds them.
    defp answering!(ctx, who, people, token) do
      set(ctx, who, %{}, people)
      assert_receive {:builder_session, ^token, {:saved, _how}}
    end

    for who <- [:master, :admin] do
      test "shows at once, and the next save there keeps it (#{who})", ctx do
        view = build(ctx, unquote(who), "ask")
        token = session(ctx.workflow).token
        :ok = DocumentSession.subscribe(token)
        assert line(view, "ask") =~ "not set up yet"

        answering!(ctx, unquote(who), [ctx.ann], token)
        refute line(view, "ask") =~ "not set up yet"
        refute newer?(view)
        refute session(ctx.workflow).dirty?
        setup = view |> element("#step-setup-ask-form") |> render() |> unmarked()
        assert setup =~ "Left empty, the people of the workflow answer: Ann One."

        typed(view, "form[id^=step-setup-ask]", %{"prompt" => "Really?"}, "prompt")
        :ok = written!(ctx.workflow)

        draft = stored(ctx).draft
        assert Workflow.Answerers.people(draft) == [ctx.ann.id]
        assert [%{"settings" => %{"prompt" => "Really?"}}] = draft["steps"]
        refute newer?(view)
      end
    end

    test "is one step to undo there, and holds what was typed before it", ctx do
      view = build(ctx, :admin, "ask")
      token = session(ctx.workflow).token
      typed(view, "form[id^=step-setup-ask]", %{"prompt" => "Really?"}, "prompt")
      :ok = written!(ctx.workflow)
      :ok = DocumentSession.subscribe(token)

      answering!(ctx, :admin, [ctx.ann], token)
      {:ok, _session} = DocumentSession.undo(token)
      :ok = written!(ctx.workflow)

      draft = stored(ctx).draft
      assert Workflow.Answerers.people(draft) == []
      assert [%{"settings" => %{"prompt" => "Really?"}}] = draft["steps"]
    end

    test "comes with a run limit of the same save", ctx do
      view = build(ctx, :admin, "trigger")
      token = session(ctx.workflow).token
      :ok = DocumentSession.subscribe(token)

      set(ctx, :admin, %{"max_run_seconds" => "3600"}, [ctx.ann])
      assert_receive {:builder_session, ^token, {:saved, _how}}
      :ok = written!(ctx.workflow)
      render(view)

      limit = "[data-testid=trigger-run-limit] [name='form[max_run_seconds]'][value='3600']"
      assert has_element?(view, limit)
      assert %{max_run_seconds: 3600, draft: draft} = stored(ctx)
      assert Workflow.Answerers.people(draft) == [ctx.ann.id]
      refute newer?(view)
    end

    test "asks to reload where the session was behind already, and writes over nothing", ctx do
      view = build(ctx, :admin, "ask")
      opts = [actor: ctx.people.master, tenant: ctx.site.id]
      :erlang.trace(view.pid, true, [:receive])

      elsewhere = put_in(stored(ctx).draft, ["steps", Access.at(0), "name"], "Elsewhere")
      behind = MishkaAutomation.save_draft!(stored(ctx), elsewhere, opts).draft_revision
      assert_receive {:trace, _page, :receive, {:automation_newer_draft, ^behind}}

      set(ctx, :admin, %{}, [ctx.ann])
      revision = behind + 1
      assert_receive {:trace, _page, :receive, {:automation_newer_draft, ^revision}}

      assert newer?(view)
      assert %{draft: draft, draft_revision: ^revision} = stored(ctx)
      assert Workflow.Answerers.people(draft) == [ctx.ann.id]
      assert [%{"name" => "Elsewhere"}] = draft["steps"]
    end
  end

  test "a start that waits for an answer asks for each thing as the one it hangs on is picked",
       ctx do
    ctx = %{ctx | workflow: workflow!(ctx.site, ctx.project, ctx.people.master, %{})}
    view = build(ctx, :admin, "trigger")
    setup = "[data-testid=trigger-setup]"
    asks? = &has_element?(view, setup, &1)
    refute asks?.("When no answer came in time")

    view
    |> element("#{setup} [id='search-select-trigger-setup-event-settings.event']")
    |> render_hook("relation_select", %{"filter" => "settings.event", "id" => @page})

    assert asks?.("When no answer came in time")
    refute asks?.("What the person reads")

    typed(view, setup <> " form", %{"fallback" => "refuse"}, "fallback")
    assert asks?.("What the person reads")

    typed(view, setup <> " form", %{"refusal" => "Ask again in a minute."}, "refusal")
    :ok = written!(ctx.workflow)
    assert [%{"settings" => settings}] = stored(ctx).draft["triggers"]

    assert %{"event" => @page, "fallback" => "refuse", "refusal" => "Ask again in a minute."} =
             settings

    typed(view, setup <> " form", %{"timeout_ms" => "1"}, "timeout_ms")
    longest = "Wait at most (ms) must be from 50 to 2,000"
    assert view |> element(setup) |> render() |> unmarked() =~ longest

    typed(view, setup <> " form", %{"timeout_ms" => "500", "fallback" => "pass"}, "fallback")
    refute view |> element(setup) |> render() |> unmarked() =~ longest
    refute asks?.("What the person reads")
  end
end
