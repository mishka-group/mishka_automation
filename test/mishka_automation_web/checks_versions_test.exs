# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.ChecksVersionsTest do
  @moduledoc """
  "Prompt versions" on Checks and learning (#41, #339): the cards of a step's prompt with their counts
  and the live version's mark, the drawer of one, the pick, and who sees them.
  """
  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.Evals, only: [shadowed!: 1, tried!: 1]

  import MishkaAutomation.Test.Titles,
    only: [answers!: 2, answers!: 3, draft: 2, ready!: 1, titles!: 3]

  alias MishkaAutomation.Learning.Prompts
  alias MishkaAutomation.Scope
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite

  @first "A title about {{input.about}}"
  @second @first <> "\nTwo words at most."
  @share_form "#checks-share form"

  setup ctx do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)
    ctx = ctx |> Map.put(:admin, admin) |> ready!()
    {workflow, suite} = titles!(ctx, "Titles", 12)
    Map.merge(ctx, %{workflow: workflow, suite: suite})
  end

  defp mine(ctx), do: [actor: ctx.admin, tenant: ctx.site.id]

  defp saved!(ctx, settings) do
    MishkaAutomation.Workflow
    |> Ash.get!(ctx.workflow.id, mine(ctx))
    |> MishkaAutomation.save_draft!(draft("Titles", settings), mine(ctx))
  end

  defp as(user), do: log_in(build_conn_for_host(), user)

  defp open(conn, params \\ %{}) do
    {:ok, view, _html} = live(conn, Routes.checks_path(Map.put(params, "tab", "prompts")))
    settled(view)
  end

  defp loop(view, key), do: element(view, "[data-testid=checks-loop-#{key}]")

  defp count(view, key),
    do:
      view
      |> element("[data-testid=checks-loop-#{key}] [data-role=value]")
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.text()
      |> String.trim()

  defp week(view), do: Enum.map(~w(versions evals shadow promoted), &count(view, &1))

  defp publish!(workflow, ctx, params),
    do:
      workflow
      |> Ash.Changeset.for_update(:publish, params, mine(ctx))
      |> Ash.update!()

  defp version(number, part \\ ""),
    do: "[data-testid=checks-version][data-number='#{number}']#{part}"

  test "a draft that is proven worse is Not promoted, beside the live version's mark", ctx do
    saved!(ctx, %{"prompt" => @second})
    view = ctx.admin |> as() |> open()
    said = view |> element(version(2, "[data-state=draft]")) |> render() |> unmarked()
    assert said =~ "Adds: Two words at most."
    assert has_element?(view, version(2), "not asked")
    assert has_element?(view, version(1, "[data-state=live]"), "Live since")

    answers!(ctx, 24, &(&1 =~ "Two words at most"))
    {:ok, _asked} = Scope.update(ctx.suite, :ask, %{draft: true}, ctx.admin)
    tried!(ctx.suite)

    view = ctx.admin |> as() |> open()
    said = view |> element(version(2, "[data-state=stopped]")) |> render() |> unmarked()
    assert said =~ "Not promoted"
    assert said =~ "0 of 12"
    assert said =~ "12 got worse"
    assert said =~ "Eval: stopped here."
    assert said =~ "Shadow: not yet."

    view |> element(version(2)) |> render_click()
    assert has_element?(view, "[data-testid=checks-version-lines] [data-mark=ins]", "Two words")
    assert has_element?(view, "[data-testid=checks-version-evals]", "12 got worse")
    refute has_element?(view, "[data-testid=checks-version-lines] [data-mark=del]")
    refute has_element?(view, "[data-testid=checks-version-shadow-start]")

    assert {:error, error} =
             MishkaAutomation.start_shadow(ctx.workflow.id, "write", %{}, mine(ctx))

    assert Exception.message(error) =~ "Its examples stop it."
  end

  test "published, the page shows it live and the one before replaced, with who did it", ctx do
    view = ctx.admin |> as() |> open()

    ctx
    |> saved!(%{"prompt" => @second, "effort" => "low"})
    |> publish!(ctx, %{unchecked: true})

    view = view |> settled() |> then(fn _held -> ctx.admin |> as() |> open() end)
    assert has_element?(view, version(2, "[data-state=live]"), "Shadow: passed over.")
    assert view |> element(version(1)) |> render() |> unmarked() =~ "Replaced by v2"

    view |> element(version(2)) |> render_click()
    assert has_element?(view, "[data-testid=checks-version-others]", "How hard it thinks")

    assert has_element?(
             view,
             "[data-testid=checks-version-drawer]",
             MishkaAutomation.People.display(ctx.admin)
           )
  end

  test "a version a master published says so, to the site and to the master", ctx do
    workflow = saved!(ctx, %{"prompt" => @second})
    {:ok, _live} = Scope.update(workflow, :publish, %{unchecked: true}, ctx.master)

    view = ctx.admin |> as() |> open()
    card = element(view, version(2, "[data-state=live]"))
    assert card |> render() |> unmarked() =~ "published by A master."
    view |> element(version(2)) |> render_click()
    assert has_element?(view, "[data-testid=checks-version-drawer]", "A master")

    card = ctx.master_conn |> open() |> element(version(2, "[data-state=live]"))
    assert card |> render() |> unmarked() =~ MishkaAutomation.People.display(ctx.master)
  end

  test "the loop counts the week's new prompts, those their examples stopped and those a person published",
       ctx do
    view = ctx.admin |> as() |> open()
    assert week(view) == ~w(0 0 0 0)
    assert view |> loop("evals") |> render() =~ "no draft was asked"

    assert has_element?(
             view,
             "[data-testid=checks-loop-shadow][data-kind=live]",
             "beside the live version"
           )

    workflow = saved!(ctx, %{"prompt" => @second})
    answers!(ctx, 24, &(&1 =~ "Two words at most"))
    {:ok, _asked} = Scope.update(ctx.suite, :ask, %{draft: true}, ctx.admin)
    tried!(ctx.suite)

    view = ctx.admin |> as() |> open()
    assert week(view) == ~w(1 1 0 0)
    assert view |> loop("evals") |> render() |> unmarked() =~ "1 did worse, stopped"

    publish!(workflow, ctx, %{anyway: "The shop needs it today."})
    view = ctx.admin |> as() |> open()
    assert week(view) == ~w(1 1 0 1)

    AdminSite.keep(ctx.master, AdminSite.all())
    assert ctx.master |> as() |> open() |> week() == ~w(1 1 0 1)

    # Archived, Prompt versions lists it no more, so no number leads there either.
    ctx.workflow.id
    |> MishkaAutomation.get_workflow!(mine(ctx))
    |> MishkaAutomation.archive_workflow!(mine(ctx))

    view = ctx.admin |> as() |> open()
    assert week(view) == ~w(0 0 0 0)
    refute has_element?(view, "[data-testid=checks-version]")
    assert ctx.master |> as() |> open() |> week() == ~w(0 0 0 0)
  end

  test "a draft runs in shadow from its drawer, the page follows it, and a person stops it",
       ctx do
    checked!(ctx, @first)
    [live] = Ash.read!(MishkaAutomation.Version, mine(ctx)) |> Enum.filter(&(&1.number == 2))
    checked!(ctx, @second, false)

    view = ctx.admin |> as() |> open()
    view |> element(version(3)) |> render_click()
    view |> element("[data-testid=checks-version-shadow-start]") |> render_click()

    view
    |> element("#checks-shadow form")
    |> render_submit(%{"form" => %{"wanted" => "2"}})

    view = settled(view)
    said = view |> element(version(3, "[data-state=shadow]")) |> render() |> unmarked()
    assert said =~ "In shadow · 0 of 2"
    assert said =~ "Shadow: now."
    assert said =~ "It waits for the next run of the live version."

    assert ctx.admin
           |> as()
           |> open()
           |> element("[data-testid=checks-loop-shadow][data-kind=now]")
           |> render()
           |> unmarked() =~ "1 in shadow now"

    answers!(ctx, 1, fn _live -> false end)
    start_run!(%{workflow_id: ctx.workflow.id, input: %{"about" => "mug 1"}}, mine(ctx))
    drain()
    answers!(ctx, 1, fn _draft -> true end)
    [shadow] = Ash.read!(MishkaAutomation.PromptShadow, mine(ctx))
    assert shadow.version_id == live.id
    render_click(view, "live_hold", %{})
    assert %{asked: 1, worse: 1} = shadowed!(shadow)
    render_click(view, "live_release", %{})
    settled(view)

    assert view |> element("[data-testid=checks-version-shadow]") |> render() |> unmarked() =~
             "In 1 run, v3 passed the checks in 0 and the live version in 1."

    view |> element("[data-testid=checks-version-shadow-stop]") |> render_click()
    render_click(view, "question_confirm", %{})
    settled(view)
    assert has_element?(view, version(3, "[data-state=draft]"))

    assert %{state: :stopped, asked: 1} =
             Ash.get!(MishkaAutomation.PromptShadow, shadow.id,
               load: [:asked],
               actor: ctx.admin,
               tenant: ctx.site.id
             )
  end

  test "a draft takes a share of the runs from its drawer, says what came of them, and is taken back",
       ctx do
    saved!(ctx, %{"prompt" => @second})
    answers!(ctx, 24, fn _asked -> false end)
    {:ok, _asked} = Scope.update(ctx.suite, :ask, %{draft: true}, ctx.admin)
    tried!(ctx.suite)

    view = ctx.admin |> as() |> open()
    view |> element(version(2)) |> render_click()
    view |> element("[data-testid=checks-version-share-start]") |> render_click()
    assert has_element?(view, "[data-testid=checks-share-pace]", "no run in the last 30 days")
    assert has_element?(view, "[data-testid=checks-share-over-press]")
    refute has_element?(view, "[data-testid=checks-share-acts]")

    view
    |> element("#checks-share form")
    |> render_submit(%{"form" => %{"share" => "50"}})

    view = settled(view)
    said = view |> element(version(2, "[data-state=share]")) |> render() |> unmarked()
    assert said =~ "On 50% of runs · 0 of 0 so far"
    assert said =~ "50%: now."
    assert said =~ "Shadow: passed over."
    refute has_element?(view, version(3))

    page = ctx.admin |> as() |> open()
    assert has_element?(page, "[data-testid=checks-loop-shadow][data-kind=now]", "a share of")

    {:ok, workflow, _html} =
      live(as(ctx.admin), Routes.workflow_path(ctx.workflow.id, "versions"))

    settled(workflow)
    assert has_element?(workflow, "[data-testid=record-tabs-versions]", ~r/Versions\s*2/)
    tag = "[data-testid=version-2] [data-testid=version-tag]"
    assert workflow |> element(tag) |> render() |> unmarked() =~ "On 50% of runs"
    refute has_element?(workflow, "[data-testid=version-2-back]")

    view |> element("[data-testid=checks-version-share-stop]") |> render_click()
    render_submit(view, "question_confirm", %{"reason" => "Too loud"})
    settled(view)
    said = view |> element(version(2, "[data-state=taken_back]")) |> render() |> unmarked()
    assert said =~ "No run of it ended. Too loud. Adds:"
    assert said =~ "50%: stopped here."

    assert %{candidate_version_id: nil} =
             Ash.get!(MishkaAutomation.Workflow, ctx.workflow.id, mine(ctx))
  end

  test "a draft that did not run in shadow takes a share once its window hears a yes to that",
       ctx do
    ctx = bare!(ctx)
    checked!(ctx, @first <> ".")
    checked!(ctx, @first <> "\nShort.", false)
    view = ctx.admin |> as() |> open(ctx.params)
    asks!(view, 3)

    assert has_element?(view, "[data-testid=checks-share-steps]", "Write a title")
    refute has_element?(view, "#{@share_form} input[name='form[yes_to_acts]']")

    view |> form(@share_form, form: %{share: "50"}) |> render_submit()
    assert has_element?(settled(view), "#checks-share", "say that you go on without")
    assert Ash.read!(MishkaAutomation.VersionShare, mine(ctx)) == []

    view |> form(@share_form, form: %{share: "50", yes_unshadowed: "true"}) |> render_submit()
    assert has_element?(settled(view), version(3, "[data-state=share]"))
    assert [%{state: :running, share: 50}] = Ash.read!(MishkaAutomation.VersionShare, mine(ctx))
  end

  test "a draft with a step that cannot be taken back takes a share once its window hears a yes to it",
       ctx do
    ctx = bare!(ctx)
    sends!(ctx)
    view = ctx.admin |> as() |> open(ctx.params)
    asks!(view, 2)

    assert has_element?(view, "[data-testid=checks-share-acts]", "Tell the list")
    refute has_element?(view, "#{@share_form} input[name='form[yes_unshadowed]']")

    view |> form(@share_form, form: %{share: "10"}) |> render_submit()
    assert has_element?(settled(view), "#checks-share", "Say yes to them first")
    assert Ash.read!(MishkaAutomation.VersionShare, mine(ctx)) == []

    view |> form(@share_form, form: %{share: "10", yes_to_acts: "true"}) |> render_submit()
    assert has_element?(settled(view), version(2, "[data-state=share]"))

    assert [%{state: :running, acts: ["Tell the list"]}] =
             Ash.read!(MishkaAutomation.VersionShare, mine(ctx))
  end

  test "an open drawer counts the runs of a share as they end", ctx do
    ctx = bare!(ctx)
    saved!(ctx, %{"prompt" => @second})

    {:ok, share} =
      MishkaAutomation.start_share(ctx.workflow.id, %{share: 50, unshadowed: true}, mine(ctx))

    view = ctx.admin |> as() |> open(ctx.params)
    view |> element(version(2)) |> render_click()
    assert has_element?(view, "[data-testid=checks-version-share]", "No run of it has ended yet.")

    picked!(ctx, share)
    render_click(view, "live_hold", %{})
    AshOban.run_trigger(share, :look)
    drain()
    render_click(view, "live_release", %{})
    settled(view)

    refute has_element?(view, "[data-testid=checks-version-share]", "No run of it has ended yet.")
    said = view |> element("[data-testid=checks-version-share]") |> render() |> unmarked()
    assert said =~ ~r/1 of \d+ runs? so far/
  end

  # A workflow with no example, so nothing has to check its draft before a share.
  defp bare!(ctx) do
    {workflow, _suite} = titles!(ctx, "Bare", 0)
    Map.merge(ctx, %{workflow: workflow, params: %{"prompt" => "#{workflow.id}:write"}})
  end

  # The window of the draft's share, opened from its drawer.
  defp asks!(view, number) do
    view |> element(version(number)) |> render_click()
    view |> element("[data-testid=checks-version-share-start]") |> render_click()
    settled(view)
  end

  # The draft with one more step, whose work leaves the site.
  defp sends!(ctx) do
    mail = %{
      "id" => "post",
      "group" => "main",
      "type" => "cms.send_email",
      "name" => "Tell the list",
      "settings" => %{"to" => "a@example.com", "subject" => "News", "body" => "Mugs"}
    }

    draft = "Titles" |> draft(%{"prompt" => @second}) |> Map.update!("steps", &(&1 ++ [mail]))

    MishkaAutomation.Workflow
    |> Ash.get!(ctx.workflow.id, mine(ctx))
    |> MishkaAutomation.save_draft!(draft, mine(ctx))
  end

  # Runs until one is of the version that has the share: a run's own id picks.
  defp picked!(ctx, share) do
    answers!(ctx, 1)
    run = start_run!(%{workflow_id: ctx.workflow.id, input: %{"about" => "mug 1"}}, mine(ctx))
    drain()
    if run.version_id != share.version_id, do: picked!(ctx, share)
  end

  test "a draft of a quiet workflow passes the share over, and says who did", ctx do
    saved!(ctx, %{"prompt" => @second})
    view = ctx.admin |> as() |> open()
    view |> element(version(2)) |> render_click()
    assert has_element?(view, "[data-testid=checks-version-evals]", "No example was asked yet.")
    view |> element("[data-testid=checks-version-share-start]") |> render_click()
    view |> element("[data-testid=checks-share-over-press]") |> render_click()
    settled(view)

    assert has_element?(view, version(2, "[data-state=draft]"), "5%: passed over.")
    assert view |> element("[data-testid=checks-version-share]") |> render() =~ "come too seldom"
  end

  # The step with a check of its answer, published or kept as the draft.
  defp checked!(ctx, prompt, live? \\ true) do
    check = %{
      "check" => "rule.length",
      "options" => %{"path" => "output.text", "most" => 20},
      "when_fails" => "note"
    }

    draft =
      "Titles"
      |> draft(%{"prompt" => prompt})
      |> Map.update!("steps", fn [step] -> [Map.put(step, "checks", [check])] end)

    workflow =
      MishkaAutomation.Workflow
      |> Ash.get!(ctx.workflow.id, mine(ctx))
      |> MishkaAutomation.save_draft!(draft, mine(ctx))

    if live?, do: publish!(workflow, ctx, %{unchecked: true}), else: workflow
  end

  test "under the versions stands what the eval set holds, to a reader of Evals", ctx do
    kase = ctx.suite |> Ash.load!(:cases, mine(ctx)) |> Map.fetch!(:cases) |> hd()
    {:ok, _held} = MishkaAutomation.hold_eval_case(kase, %{held: true}, mine(ctx))

    view = ctx.admin |> as() |> open()
    set = view |> element("[data-testid=checks-versions-set]") |> render() |> unmarked()
    assert set =~ ~r/examples with a known answer.*12/s
    assert set =~ ~r/spent on evals this month/
    assert set =~ "no run waits to be read"
    assert set =~ "11 + 1"

    link = Routes.eval_suite_path(ctx.suite.id)
    assert has_element?(view, "a[data-testid=checks-versions-suite][href='#{link}']")

    {bare, _suite} = titles!(ctx, "Bare", 0)
    assert Prompts.examples?(ctx.workflow.id, ctx.site.id)
    refute Prompts.examples?(bare.id, ctx.site.id)

    assert ctx.admin
           |> as()
           |> open()
           |> has_element?("p[data-testid=checks-versions-set]", "no example yet")

    reads = ["admin:dashboard:automation:workflow"]
    view = reads |> create_user_with_permissions!(site_id: ctx.site.id) |> as() |> open()
    refute has_element?(view, "[data-testid=checks-versions-set]")
    refute has_element?(view, "[data-testid=checks-versions-error]")
  end

  test "another prompt is picked by its address, and one with no version says so", ctx do
    {other, _suite} = titles!(ctx, "Descriptions", 1)
    saved!(ctx, %{"prompt" => @second})

    view = ctx.admin |> as() |> open()
    refute has_element?(view, version(2))

    view
    |> element("[data-testid=checks-versions-pick] form")
    |> render_change(%{"form" => %{"prompt" => "#{ctx.workflow.id}:write"}})

    settled(view)
    assert_patched(view, Routes.checks_path(tab: "prompts", prompt: "#{ctx.workflow.id}:write"))
    assert has_element?(view, version(2))

    view = ctx.admin |> as() |> open(%{"prompt" => "gone:write"})
    assert has_element?(view, "[data-testid=checks-versions-none]", "no version yet")
    assert has_element?(view, "[data-testid=checks-versions-pick]")
    refute has_element?(view, version(1))

    view = ctx.admin |> as() |> open(%{"prompt" => "#{other.id}:write"})
    view |> element(version(1)) |> render_click()
    assert has_element?(view, "#checks-version-drawer a[href*='#{other.id}']")
  end

  test "an open version is in the address: a reload opens it, Back closes it, a gone one says so",
       ctx do
    saved!(ctx, %{"prompt" => @second})
    prompt = "#{ctx.workflow.id}:write"

    for conn <- [as(ctx.admin), ctx.master_conn] do
      view = open(conn)
      view |> element(version(1)) |> render_click()
      address = Routes.checks_path(tab: "prompts", prompt: prompt, version: "1")
      assert_patch(view, address)
      settled(view)
      assert has_element?(view, "[data-testid=checks-version-drawer]")

      # The browser's Back stays on the tab.
      render_patch(view, Routes.checks_path(tab: "prompts"))
      refute view |> settled() |> has_element?("[data-testid=checks-version-drawer]")

      {:ok, again, _html} = live(conn, address)
      assert again |> settled() |> has_element?("[data-testid=checks-version-drawer]")
      render_click(again, "close_window", %{"id" => "checks-version-drawer"})
      assert_patch(again, Routes.checks_path(tab: "prompts", prompt: prompt))

      gone = open(conn, %{"prompt" => prompt, "version" => "77"})
      assert has_element?(gone, "[data-testid=checks-version-gone]")
    end
  end

  test "a role with no Workflows is told why it sees none, and a master on All sites picks one of the list",
       ctx do
    checks = ["admin:dashboard:automation:checks"]
    view = checks |> create_user_with_permissions!(site_id: ctx.site.id) |> as() |> open()
    assert has_element?(view, "[data-testid=checks-versions-role]")
    refute has_element?(view, "[data-testid=checks-version]")

    assert ctx.master_conn |> open() |> has_element?(version(1))
    AdminSite.keep(ctx.master, AdminSite.all())
    view = ctx.master |> as() |> open()
    refute has_element?(view, version(1))
    view |> element("[data-testid=checks-prompts-row]") |> render_click()
    settled(view)
    assert has_element?(view, version(1))
    assert has_element?(view, "[data-testid=checks-versions-site]", ctx.site.name)
    view |> element("[data-testid=checks-prompts-back]") |> render_click()
    assert view |> settled() |> has_element?("[data-testid=checks-prompts-row]")
  end
end
