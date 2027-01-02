# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.ChecksLessonsTest do
  @moduledoc """
  The Lessons section of Checks and learning (#338) in a browser's shoes: a proposed lesson is
  approved for the place picked, dismissed, retired and brought back, each with its Undo; what each
  person may read and do; a master on a site and on All sites; and a second person's page that follows.
  """
  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.Knowledge, only: [memory!: 1, share_request: 1]

  alias MishkaAutomation.{EvalRun, KnowledgeNote, Learning, People, Wait}
  alias MishkaAutomation.Learning.{LessonPick, Lessons}
  alias MishkaAutomation.Test.AI
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite

  @text "Quote only what the page says."

  setup ctx do
    admin =
      create_user_with_permissions!(
        ~w(admin:dashboard:automation:* admin:dashboard:automation:knowledge:share),
        site_id: ctx.site.id
      )

    project = create_project!(%{name: "Content"}, actor: admin, tenant: ctx.site.id)
    ctx = Map.merge(ctx, %{admin: admin, project: project})
    workflow = workflow!(ctx)
    Map.merge(ctx, %{workflow: workflow, lesson: lesson!(ctx, workflow)})
  end

  defp workflow!(ctx, name \\ "Release post") do
    draft = %{
      "meta" => %{"name" => name},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "desk", "name" => "Desk"}],
      "steps" => [
        %{
          "id" => "write",
          "group" => "desk",
          "type" => "ai.generate",
          "name" => "Write the post",
          "settings" => %{"prompt" => "Write it."}
        }
      ]
    }

    published_workflow!(%{project_id: ctx.project.id, draft: draft},
      actor: ctx.admin,
      tenant: ctx.site.id
    )
  end

  # What the night leaves (`MishkaAutomation.Learning.ProposalsTest` proves it from real answers).
  defp lesson!(ctx, workflow, text \\ @text) do
    memory = memory!(ctx.site)

    KnowledgeNote
    |> Ash.Changeset.for_create(
      :learn,
      %{
        memory_id: memory.id,
        workflow_id: workflow.id,
        title: text,
        text: text,
        source: "From 2 answers people refused or sent back",
        about_workflow_id: workflow.id,
        about_step_id: "write",
        about_ask_id: "ask"
      },
      tenant: ctx.site.id,
      authorize?: false
    )
    |> Ash.create!()
  end

  defp again(ctx),
    do:
      Ash.get!(KnowledgeNote, ctx.lesson.id,
        action: :engine_read,
        tenant: ctx.site.id,
        authorize?: false
      )

  defp as(user), do: log_in(build_conn_for_host(), user)

  defp open(conn, tab \\ nil) do
    {:ok, view, _html} = live(conn, Routes.checks_path(tab: "lessons", lessons: tab))
    settled(view)
  end

  defp press(view, testid) do
    view |> element("[data-testid=#{testid}]") |> render_click()
    settled(view)
  end

  defp count(view, tab),
    do:
      view
      |> element("[data-testid=checks-lessons-tabs-#{tab}]")
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.text()
      |> String.replace(~r/\D/, "")

  defp approve(view, to) do
    view
    |> element("[data-testid=lessons-row] form")
    |> render_submit(%{"to" => to})

    settled(view)
  end

  defp answer(view, reason) do
    view
    |> element("#admin-question-dialog")
    |> render_submit(%{"reason" => reason})

    settled(view)
  end

  test "approved for the place picked, it is active there, and Undo takes it back", ctx do
    view = ctx.admin |> as() |> open()
    assert has_element?(view, "[data-testid=lessons-open]", @text)
    assert has_element?(view, "[data-testid=lessons-open]", "Release post")
    assert count(view, "proposed") == "1"

    for {place, name} <- [step: "Write the post", workflow: "Release post", project: "Content"],
        do:
          assert(
            has_element?(view, "[data-testid=lessons-place] option[value=#{place}]", name),
            "#{place} is #{name}"
          )

    assert has_element?(view, "[data-testid=lessons-place] option[value=site]")

    approve(view, "step")
    assert %{state: :fresh, scope: :step, step_id: "write"} = again(ctx)
    assert has_element?(view, "[data-testid=lessons-empty]", "No lesson waits for you")
    assert render(view) =~ "The next run there reads it."
    assert {count(view, "proposed"), count(view, "active")} == {"0", "1"}

    active = ctx.admin |> as() |> open("active")
    assert has_element?(active, "[data-testid=lessons-reach]", "Write the post")
    assert has_element?(active, "[data-testid=lessons-effect][data-verdict=early]")

    undo(view)
    assert %{state: :needs_approval} = again(ctx)
    assert has_element?(view, "[data-testid=lessons-open]", @text)
  end

  test "the open lesson is in the address, which opens it again on its own tab", ctx do
    conn = as(ctx.admin)
    view = open(conn)
    press(view, "lessons-open")
    assert assert_patch(view) =~ "lesson=#{ctx.lesson.id}"

    {:ok, again, _html} =
      live(conn, Routes.checks_path(tab: "lessons", lessons: "active", lesson: ctx.lesson.id))

    assert again |> settled() |> has_element?("[data-testid=checks-lessons-drawer]")

    render_click(again, "close_window", %{"id" => "checks-lesson-drawer"})
    refute assert_patch(again) =~ "lesson="

    {:ok, gone, _html} =
      live(conn, Routes.checks_path(tab: "lessons", lesson: Ash.UUID.generate()))

    assert gone |> settled() |> render() =~ "This lesson is not here any more."
  end

  test "a lesson kept before its workflow was written with it still names it, or says it is not known",
       ctx do
    text = "Say who sells the mug."

    older =
      KnowledgeNote
      |> Ash.Changeset.for_create(
        :learn,
        %{memory_id: memory!(ctx.site).id, workflow_id: ctx.workflow.id, title: text, text: text},
        tenant: ctx.site.id,
        authorize?: false
      )
      |> Ash.create!()

    row = "[data-testid=lessons-row]:has([value='#{share_request(older).id}'])"
    view = ctx.admin |> as() |> open()
    assert has_element?(view, "#{row} [data-testid=lessons-open]", "Release post")
    assert has_element?(view, "#{row} label:has([value=workflow])", "Release post")

    Ash.Seed.update!(older, %{workflow_id: nil})
    view = ctx.admin |> as() |> open()
    assert has_element?(view, "#{row} [data-testid=lessons-open]", "its workflow is not known")
  end

  defp undo(view) do
    view |> element("[data-role=gervaz-toast-undo]") |> render_click()
    settled(view)
  end

  describe "the list is kept to" do
    setup ctx do
      {:ok, desk} =
        MishkaAutomation.create_project(%{name: "Shop"}, actor: ctx.admin, tenant: ctx.site.id)

      other = workflow!(%{ctx | project: desk}, "Shop mail")
      %{other: lesson!(ctx, other, "Say the price with its currency."), mail: other}
    end

    test "the words typed, which its address holds, and a search of nothing offers them all",
         ctx do
      view = ctx.admin |> as() |> open()
      assert count(view, "proposed") == "2"
      find(view, "currency price")
      assert assert_patch(view) =~ "q=currency"
      assert lessons(view) == [ctx.other.id]
      assert count(view, "proposed") == "1"

      find(view, "100%")
      assert lessons(view) == []
      refute has_element?(view, "[data-testid=lessons-empty]")
      press(view, "lessons-none-every")
      assert Enum.sort(lessons(view)) == Enum.sort([ctx.lesson.id, ctx.other.id])
    end

    test "a workflow and a step of it, each named and taken away by its chip", ctx do
      view = ctx.admin |> as() |> open()
      assert offered(view, "workflow") =~ "Shop mail"
      pick(view, "workflow", ctx.mail.id)
      assert lessons(view) == [ctx.other.id]
      assert words(view, "checks-lessons-workflow") =~ "Workflow: Shop mail"
      press(view, "checks-lessons-workflow")
      assert length(lessons(view)) == 2

      assert offered(view, "step") =~ "Write the post · Shop mail"
      pick(view, "step", LessonPick.step(ctx.mail.id, "write"))
      assert lessons(view) == [ctx.other.id]
      assert words(view, "checks-lessons-step") =~ "Step: Write the post"

      for wrong <- [[workflow: "nope"], [step: "nope"], [step: "nope:write"]] do
        {:ok, view, _html} = live(as(ctx.admin), Routes.checks_path([tab: "lessons"] ++ wrong))
        assert view |> settled() |> lessons() |> length() == 2
      end
    end

    test "those that got worse, among the active ones alone", ctx do
      for lesson <- [ctx.lesson, ctx.other],
          do: {:ok, _yes} = Lessons.approve(share_request(lesson).id, "workflow", ctx.admin)

      answered!(ctx, ctx.workflow, 9, 5)
      answered!(ctx, ctx.mail, 9, 10)

      view = ctx.admin |> as() |> open("active")
      assert length(lessons(view)) == 2
      press(view, "checks-lessons-pick-worse")
      assert lessons(view) == [ctx.lesson.id]
      assert has_element?(view, "[data-testid=lessons-effect][data-verdict=less]")
      refute has_element?(view, "[data-testid=checks-lessons-pick-worse]")
      press(view, "checks-lessons-worse")
      assert length(lessons(view)) == 2
    end

    test "none that got worse: the list says none matches, not that none is active", ctx do
      {:ok, _yes} = Lessons.approve(share_request(ctx.lesson).id, "workflow", ctx.admin)

      view = ctx.admin |> as() |> open("active")
      press(view, "checks-lessons-pick-worse")
      assert lessons(view) == []
      assert has_element?(view, "[data-testid=lessons-none]")
      refute has_element?(view, "[data-testid=lessons-empty]")
      press(view, "lessons-none-every")
      assert lessons(view) == [ctx.lesson.id]
    end
  end

  defp lessons(view),
    do:
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=lessons-row]")
      |> LazyHTML.attribute("data-lesson")

  defp words(view, testid),
    do: view |> element("[data-testid=#{testid}]") |> render() |> unmarked()

  defp find(view, words) do
    view
    |> element("[data-testid=checks-find-lessons] form")
    |> render_change(%{"form" => %{"lessons" => words}})

    settled(view)
  end

  # What the picker of `key` offers once its box is pressed.
  defp offered(view, key) do
    press(view, "checks-pick-" <> key)

    view
    |> element("[data-testid=checks-picker] [id^=search-select-][id$=-pick]")
    |> render_hook("relation_focus", %{"filter" => "pick"})

    settled(view)
    words(view, "checks-picker")
  end

  defp pick(view, _key, value) do
    view
    |> element("[data-testid=checks-picker] form")
    |> render_change(%{"form" => %{"pick" => value}})

    settled(view)
  end

  # Ten answers on the card of `workflow` a day before its lesson was active and ten since, of which
  # `before` and `since` said yes. No action writes an answer of another day.
  defp answered!(ctx, workflow, before, since) do
    run = start_run!(%{workflow_id: workflow.id}, actor: ctx.admin, tenant: ctx.site.id)
    now = DateTime.utc_now()

    for {day, good} <- [{-1, before}, {1, since}], n <- 1..10 do
      Ash.Seed.seed!(
        Wait,
        %{
          site_id: ctx.site.id,
          run_id: run.id,
          step_id: "ask",
          visit: 1,
          kind: :decision,
          state: :answered,
          answer_kind: if(n <= good, do: :approved, else: :rejected),
          answered_at: DateTime.add(now, day, :day),
          answered_by_id: ctx.admin.id
        },
        tenant: ctx.site.id
      )
    end
  end

  test "a lesson and its note in Knowledge lead to each other", ctx do
    view = ctx.admin |> as() |> open()
    assert has_element?(view, "a[data-testid=checks-lessons-knowledge][href*='kind=les']")
    press(view, "lessons-open")
    note = Routes.knowledge_note_path(ctx.lesson.id)
    assert has_element?(view, "a[data-testid=checks-lessons-note][href='#{note}']")
    refute has_element?(view, "[data-testid=checks-lessons-runs]")
    assert has_element?(view, "[data-testid=checks-lessons-untried]", "no examples yet")
    examples = Routes.workflow_path(ctx.workflow.id, "checks")
    assert has_element?(view, "a[data-testid=checks-lessons-examples][href='#{examples}']")

    {:ok, page, _html} = live(as(ctx.admin), note)
    link = page |> settled() |> element("a[data-testid=knowledge-note-lesson-open]")
    {:ok, view, _html} = link |> render_click() |> follow_redirect(as(ctx.admin))
    assert view |> settled() |> has_element?("[data-testid=checks-lessons-drawer]")

    # Dismissed, it is on no tab, so its note leads to none.
    {:ok, _narrow} = Lessons.dismiss(share_request(ctx.lesson).id, "Known already.", ctx.admin)
    {:ok, page, _html} = live(as(ctx.admin), note)
    refute page |> settled() |> has_element?("[data-testid=knowledge-note-lesson]")
  end

  test "a note's page does not lead to a lesson the reader may not open", ctx do
    {:ok, _yes} = Lessons.approve(share_request(ctx.lesson).id, "site", ctx.admin)
    note = Routes.knowledge_note_path(ctx.lesson.id)
    knowledge = "admin:dashboard:automation:knowledge"

    for {permissions, leads?} <- [
          {[knowledge], false},
          {[knowledge, "admin:dashboard:automation:checks"], true}
        ] do
      reader = create_user_with_permissions!(permissions, site_id: ctx.site.id)
      {:ok, page, _html} = live(as(reader), note)
      shown? = page |> settled() |> has_element?("[data-testid=knowledge-note-lesson]")
      assert shown? == leads?, "#{inspect(permissions)} leads there: #{shown?}"
    end
  end

  # `config/test.exs` holds the guard for ten minutes, so the second press always comes too early.
  test "a late second click does not approve the lesson that took the row's place", ctx do
    next = lesson!(ctx, ctx.workflow, "Name the version in the title.")
    view = ctx.admin |> as() |> open()

    for lesson <- [ctx.lesson, next],
        do:
          view
          |> with_target("#lessons")
          |> render_click("approve", %{"request" => share_request(lesson).id, "to" => "project"})

    settled(view)
    assert %{state: :fresh} = again(ctx)
    assert %{state: :open} = share_request(next)
    assert count(view, "proposed") == "1"
    assert render(view) =~ "The list just moved."
  end

  test "a proposed lesson says it is being tried, what the trial found and what it costs", ctx do
    engine = [tenant: ctx.site.id, authorize?: false]
    suite = MishkaAutomation.Test.Evals.workflow_suite!(ctx.workflow, ctx.admin)
    asked = %{"lesson" => %{"note_id" => ctx.lesson.id}}
    given = %{suite_id: suite.id, why: "lesson", asked_for: asked, cases: 12}
    run = EvalRun |> Ash.Changeset.for_create(:begin, given, engine) |> Ash.create!()
    view = ctx.admin |> as() |> open()
    assert has_element?(view, "[data-testid=lessons-tried]", "It is being tried")
    assert has_element?(view, "[data-testid=lessons-tried]", "A trial costs a run of the suite.")
    assert has_element?(view, "[data-testid=lessons-row] [data-mark=tried][data-state=now]")

    kept = %{"compared" => 12, "same" => 9, "better" => 3, "worse" => 0, "new" => 0}
    done = %{report: %{"publish" => kept}, cost: Decimal.new("0.03"), left_out: 0}
    run |> Ash.Changeset.for_update(:finish_apart, done, engine) |> Ash.update!()

    view = ctx.admin |> as() |> open()
    said = view |> element("[data-testid=lessons-tried]") |> render() |> unmarked()
    assert said =~ "With it: 9 answers are as good. 3 are better."
    assert said =~ "this one $0.03."

    press(view, "lessons-open")
    assert has_element?(view, "[data-testid=checks-lessons-tried]", "3 are better.")
    assert has_element?(view, "[data-testid=checks-lessons-tried] a[href*='run=#{run.id}']")
    drawer = "[data-testid=checks-lessons-drawer]"
    assert has_element?(view, "#{drawer} [data-mark=compared][data-state=done]")
    assert has_element?(view, "#{drawer} [data-mark=yes][data-state=now]")
  end

  test "dismissed with a reason it needs, it is on no tab and no run reads it", ctx do
    view = ctx.admin |> as() |> open()
    press(view, "lessons-dismiss")
    answer(view, "It is in the house style.")
    assert %{state: :needs_approval} = again(ctx)
    assert share_request(ctx.lesson) == nil
    assert for(tab <- ~w(proposed active retired), do: count(view, tab)) == ~w(0 0 0)
    undo(view)
    assert %{state: :open} = share_request(ctx.lesson)
  end

  test "made part of the prompt, only the draft of its step says it and Prompt versions shows it",
       ctx do
    view = ctx.admin |> as() |> open()
    approve(view, "workflow")

    view = ctx.admin |> as() |> open("active")
    press(view, "lessons-open")
    assert has_element?(view, "[data-testid=checks-lessons-prompt-says]", "Write the post")
    press(view, "checks-lessons-prompt")
    assert has_element?(view, "[data-testid=checks-lessons-prompt-adds] [data-mark=ins]", @text)

    window = element(view, "#checks-lesson-prompt form")
    assert render(window) =~ @text
    render_submit(window, %{"form" => %{"instructions" => "Write for buyers.\n" <> @text}})
    settled(view)

    draft =
      MishkaAutomation.get_workflow!(ctx.workflow.id, actor: ctx.admin, tenant: ctx.site.id).draft

    assert [%{"settings" => %{"instructions" => "Write for buyers.\n" <> @text}}] = draft["steps"]
    assert view |> render() |> unmarked() =~ "has it. It has no examples to try it on"

    {:ok, prompts, _html} = live(as(ctx.admin), Routes.checks_path(tab: "prompts"))
    card = "[data-testid=checks-version][data-number='2'][data-state=draft]"

    assert prompts |> settled() |> element(card) |> render() |> unmarked() =~
             "Adds: Write for buyers."

    view = ctx.admin |> as() |> open("active")
    press(view, "lessons-open")
    assert has_element?(view, "[data-testid=checks-lessons-prompt-says]", "says it already")
    refute has_element?(view, "[data-testid=checks-lessons-prompt]")
  end

  test "a model works the lesson into the prompt, and the form holds its words to change and save",
       ctx do
    ctx = MishkaAutomation.Test.Titles.ready!(ctx)
    view = ctx.admin |> as() |> open()
    approve(view, "workflow")

    view = ctx.admin |> as() |> open("active")
    press(view, "lessons-open")
    press(view, "checks-lessons-prompt")
    text = "Say only what the release says."
    AI.expect_call(ctx.stand_in, {:object, %{"instructions" => text}})
    view |> element("[data-testid=checks-lessons-wording-ask]") |> render_click()
    render_async(view, 5_000)

    assert has_element?(view, "[data-testid=checks-lessons-wording]", "The model wrote this.")
    assert has_element?(view, "[data-testid=checks-lessons-prompt-adds] [data-mark=ins]", text)
    window = element(view, "#checks-lesson-prompt form")
    assert render(window) =~ text
    render_submit(window, %{"form" => %{"instructions" => text}})
    settled(view)

    draft =
      MishkaAutomation.get_workflow!(ctx.workflow.id, actor: ctx.admin, tenant: ctx.site.id).draft

    assert [%{"settings" => %{"instructions" => ^text}}] = draft["steps"]
  end

  test "somebody who may not change the workflow is not offered its prompt", ctx do
    view = ctx.admin |> as() |> open()
    approve(view, "site")

    view =
      ~w(admin:dashboard:automation:checks admin:dashboard:automation:knowledge)
      |> create_user_with_permissions!(site_id: ctx.site.id)
      |> as()
      |> open("active")

    press(view, "lessons-open")
    assert has_element?(view, "[data-testid=checks-lessons-effect]")
    refute has_element?(view, "[data-testid=checks-lessons-prompt]")
    refute has_element?(view, "[data-testid=checks-lessons-prompt-says]")
  end

  test "retired with a reason it needs, it says who and why, and comes back", ctx do
    view = ctx.admin |> as() |> open()
    approve(view, "workflow")

    view = ctx.admin |> as() |> open("active")
    press(view, "lessons-open")

    assert render(element(view, "[data-testid=checks-lessons-drawer]")) =~
             People.display(ctx.admin)

    assert has_element?(view, "[data-testid=checks-lessons-effect]", "Too early to say.")
    press(view, "checks-lessons-retire")
    answer(view, "It made them longer.")
    assert %{state: :old, old_reason: "It made them longer."} = again(ctx)

    view = ctx.admin |> as() |> open("retired")

    assert view
           |> element("[data-testid=lessons-row]")
           |> render()
           |> String.replace(["\u2068", "\u2069"], "") =~
             "by #{People.display(ctx.admin)}: It made them longer."

    press(view, "lessons-back")
    assert %{state: :fresh} = again(ctx)
    assert has_element?(view, "[data-testid=lessons-empty]", "No lesson is retired")
    assert view |> render() |> unmarked() =~ "reads it: #{@text}"

    undo(view)
    assert %{state: :old, old_reason: "It made them longer."} = again(ctx)
  end

  test "each approval keeps its own Undo in its drawer, its person's alone, and is named", ctx do
    other = lesson!(ctx, ctx.workflow, "Name the version in the title.")

    for text <- [@text, "Name the version in the title."] do
      view = ctx.admin |> as() |> open()

      view
      |> element("[data-testid=lessons-row]:has([data-testid=lessons-open]) form", text)
      |> render_submit(%{"to" => "project"})

      settled(view)
      assert view |> render() |> unmarked() =~ "The next run there reads it. #{text}"
    end

    pressed = fn view ->
      view |> element("[data-testid=lessons-open]", @text) |> render_click()
      settled(view)
    end

    theirs = ctx.master_conn |> open("active") |> then(pressed)
    refute has_element?(theirs, "[data-testid=checks-lessons-undo]")

    mine = ctx.admin |> as() |> open("active") |> then(pressed)
    press(mine, "checks-lessons-undo")
    assert %{state: :needs_approval} = again(ctx)
    assert %{state: :approved} = approved(ctx, other)

    late = DateTime.add(DateTime.utc_now(), -601, :second)
    Ash.Seed.update!(approved(ctx, other), %{decided_at: late})
    view = ctx.admin |> as() |> open("active")
    press(view, "lessons-open")
    refute has_element?(view, "[data-testid=checks-lessons-undo]")
  end

  @toast_undo "[data-role=gervaz-toast-undo]"

  test "undone in the drawer, its first message goes too; pressed late elsewhere it changes nothing",
       ctx do
    view = ctx.admin |> as() |> open()
    approve(view, "project")
    assert has_element?(view, @toast_undo)
    elsewhere = ctx.admin |> as() |> open()

    view |> element("[data-testid=checks-lessons-tabs-active]") |> render_click()
    settled(view)
    press(view, "lessons-open")
    press(view, "checks-lessons-undo")
    assert %{state: :needs_approval} = again(ctx)
    assert render(view) =~ "The answer was taken back."
    refute has_element?(view, @toast_undo)

    for {step, id, said} <- [
          {:undo, share_request(ctx.lesson).id, "This request has no answer to take back."},
          {:retire, {ctx.lesson.id, "Old."}, "Nothing was changed"},
          {:back, ctx.lesson.id, "Nothing was changed"}
        ] do
      undo = {:checks_lesson, step, id, ctx.site.id}
      send(elsewhere.pid, {:gervaz_toast, :ok, "Done.", undo: undo})
      undo(elsewhere)
      assert render(elsewhere) =~ said
      assert %{state: :needs_approval} = again(ctx)
    end
  end

  defp approved(ctx, lesson),
    do:
      lesson
      |> Ash.load!(:share_requests, tenant: ctx.site.id, authorize?: false)
      |> Map.fetch!(:share_requests)
      |> hd()

  test "its times are the site's, with the zone named", ctx do
    view = ctx.admin |> as() |> open()
    approve(view, "project")

    site_zone!(ctx, "Europe/Berlin")

    Ash.Seed.update!(again(ctx), %{active_since: ~U[2026-07-01 23:30:00.000000Z]})
    view = ctx.admin |> as() |> open("active")
    press(view, "lessons-open")

    assert has_element?(
             view,
             "[data-testid=checks-lessons-drawer]",
             "Jul 2, 2026, 01:30"
           )
  end

  test "a second person's page follows what the first one answered", ctx do
    first = ctx.admin |> as() |> open()
    second = ctx.master_conn |> open()
    ref = watch_telemetry([MishkaCmsCoreWeb.Live.Admin.LivePage.settled_event()])
    approve(first, "project")
    assert_receive {[:mishka_cms, :live_page, :settled], ^ref, _counts, _page}
    settled(second)
    assert has_element?(second, "[data-testid=lessons-empty]")
  end

  test "an open drawer follows its lesson when somebody else answers it", ctx do
    view = ctx.admin |> as() |> open()
    approve(view, "project")

    view = ctx.admin |> as() |> open("active")
    press(view, "lessons-open")
    assert has_element?(view, "[data-testid=checks-lessons-effect]")
    heard = watch_telemetry([MishkaCmsCoreWeb.Live.Admin.LivePage.settled_event()])

    # Held while it happens, so that letting it go is one move of everything, read at once.
    follows = fn change ->
      render_click(view, "live_hold", %{})
      {:ok, _done} = change.()
      render_click(view, "live_release", %{})
      assert_receive {[:mishka_cms, :live_page, :settled], ^heard, _counts, _page}
      settled(view)
    end

    approved = approved(ctx, ctx.lesson)
    follows.(fn -> Learning.Lessons.undo(approved.id, ctx.admin) end)
    refute has_element?(view, "[data-testid=checks-lessons-effect]")
    refute has_element?(view, "[data-testid=checks-lessons-retire]")
    assert has_element?(view, "[data-testid=checks-lessons-drawer]", "How far it can reach")

    open = share_request(ctx.lesson)
    follows.(fn -> Learning.Lessons.dismiss(open.id, "In the house style.", ctx.admin) end)
    refute has_element?(view, "[data-testid=checks-lessons-drawer]")
  end

  describe "who" do
    test "a person who may not share reads the active ones, with no button", ctx do
      reader =
        create_user_with_permissions!(
          ~w(admin:dashboard:automation:checks admin:dashboard:automation:knowledge
             admin:dashboard:automation:workflow),
          site_id: ctx.site.id
        )

      Ash.Seed.seed!(MishkaAutomation.ProjectMember, %{
        site_id: ctx.site.id,
        project_id: ctx.project.id,
        user_id: reader.id,
        role: :viewer
      })

      view = reader |> as() |> open()
      refute has_element?(view, "[data-testid=checks-lessons-tabs-proposed]")
      assert has_element?(view, "[data-testid=lessons-empty]", "No lesson is active")

      view
      |> with_target("#lessons")
      |> render_click("approve", %{"request" => share_request(ctx.lesson).id, "to" => "site"})

      assert %{state: :needs_approval} = again(ctx)

      ctx.admin |> as() |> open() |> approve("project")
      view = reader |> as() |> open()
      press(view, "lessons-open")
      assert has_element?(view, "[data-testid=checks-lessons-drawer]", "Content")
      refute has_element?(view, "[data-testid=checks-lessons-retire]")
    end

    test "a role with no Knowledge is told so, and another site's person sees none", ctx do
      checks = ["admin:dashboard:automation:checks"]
      view = checks |> create_user_with_permissions!(site_id: ctx.site.id) |> as() |> open()
      assert has_element?(view, "[data-testid=checks-lessons-role]")

      stranger =
        create_user_with_permissions!(["admin:dashboard:automation:*"],
          site_id: create_site!().id
        )

      assert for(tab <- Learning.Lessons.tabs(), do: Learning.Lessons.rows(stranger, tab)) == [
               [],
               [],
               []
             ]
    end

    test "a master on All sites reads it with its site", ctx do
      view = open(ctx.master_conn)
      assert has_element?(view, "[data-testid=lessons-open]", @text)
      refute has_element?(view, "[data-testid=lessons-site]")

      AdminSite.keep(ctx.master, AdminSite.all())
      view = ctx.master |> as() |> open()
      assert has_element?(view, "[data-testid=lessons-open]", @text)
      assert has_element?(view, "[data-testid=lessons-site]", ctx.site.name)
    end
  end

  test "the drawer of a proposed one says what people refused", ctx do
    run = start_run!(%{workflow_id: ctx.workflow.id}, actor: ctx.admin, tenant: ctx.site.id)

    card =
      Ash.Seed.seed!(Wait, %{
        site_id: ctx.site.id,
        run_id: run.id,
        workflow_id: ctx.workflow.id,
        step_id: "ask",
        kind: :decision,
        state: :answered,
        answer: %{"answer" => "rejected", "note" => "It invents a price."},
        answer_kind: :rejected,
        answered_at: DateTime.utc_now()
      })

    Ash.Seed.update!(ctx.lesson, %{from_card_ids: [card.id]})
    view = ctx.admin |> as() |> open()
    press(view, "lessons-open")
    assert has_element?(view, "[data-testid=checks-lessons-drawer]", "It invents a price.")
  end
end
