# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.ArchivedTest do
  @moduledoc """
  An archived workflow runs nothing (ADR 0058): a card of its runs can't be answered from then on, a
  minute later its runs end with the archive's reason, and an Undo before that loses nothing. The
  question says how many end, and a master and a site's admin read the same. Until it is restored
  nothing on its page starts or changes it: each button rests and says why, and the action behind it
  refuses too.
  """
  # The job queue is every test's.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Later
  import MishkaAutomation.Test.NeededTool, only: [step: 3]
  import MishkaCmsCore.Test.Admin
  import MishkaCmsCore.Test.Text

  require Ash.Query

  alias MishkaAutomation.{Budget, People, Run, Scope, Trigger, Wait}
  alias MishkaAutomation.Workflow.{Archived, PutBack}
  alias MishkaCmsCore.Accounts.AdminSite

  @root "/admin/dashboard/automation"

  setup :serve_localhost!

  setup :automation_site

  setup ctx do
    {:ok, opts: [actor: ctx.admin, tenant: ctx.site.id]}
  end

  defp asks!(ctx, name) do
    draft = %{
      "meta" => %{"name" => name},
      "triggers" => [%{"type" => "manual"}],
      "groups" => for(key <- ~w(ask log), do: %{"key" => key, "name" => key}),
      "steps" => [
        step("ask", "approval", %{"prompt" => "Publish it?", "answered_by" => ["role:publisher"]}),
        step("log", "flow.log", %{"level" => "info", "message" => "Went on"})
      ],
      "pipes" => [%{"from" => "ask", "to" => "log", "on" => "approved"}]
    }

    published_workflow!(%{project_id: ctx.project.id, draft: draft}, ctx.opts)
  end

  defp run!(ctx, workflow) do
    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
    drain()
    run
  end

  defp run(ctx, %{id: id}), do: Ash.get!(Run, id, ctx.opts)

  defp card(ctx, run),
    do: Wait |> Ash.Query.filter(run_id == ^run.id) |> Ash.read_one!(ctx.opts)

  defp archive!(ctx, workflow),
    do: MishkaAutomation.archive_workflow!(workflow, %{reason: "Replaced"}, ctx.opts)

  # The site's admin, and a master who works in that site.
  defp people(ctx) do
    master = create_user_with_permissions!(["*"])
    :ok = AdminSite.keep(master, ctx.site.id)
    [ctx.admin, master]
  end

  test "its runs end a minute later with the reason, their cards with them, and no other's",
       ctx do
    [old, other] = for name <- ["Old", "Other"], do: asks!(ctx, name)
    [ends, goes_on] = for workflow <- [old, other], do: run!(ctx, workflow)
    held = Ash.Seed.seed!(Run, held(ctx, old))

    archive!(ctx, old)
    drain()
    assert %{state: :waiting} = run(ctx, ends)

    minute_later(old)
    assert %{state: :cancelled, stopped_by_id: by, error: why} = run(ctx, ends)
    assert by == ctx.admin.id
    assert unmarked(why) == "Its workflow was archived: Replaced"
    assert run(ctx, held).state == :cancelled
    assert card(ctx, ends).state == :cancelled

    assert run(ctx, goes_on).state == :waiting
    MishkaAutomation.answer_wait!(card(ctx, goes_on), %{"answer" => "approved"}, ctx.opts)
    drain()
    assert run(ctx, goes_on).state == :succeeded
  end

  defp held(ctx, workflow),
    do: %{
      site_id: ctx.site.id,
      workflow_id: workflow.id,
      version_id: workflow.live_version_id,
      state: :held,
      held_for: :per_minute,
      started_by_kind: :event
    }

  test "a card of an archived workflow is answered by nobody, and says why", ctx do
    workflow = asks!(ctx, "Old")
    run = run!(ctx, workflow)
    archive!(ctx, workflow)

    for person <- people(ctx), answer <- ~w(approved rejected) do
      opts = [actor: person, tenant: ctx.site.id]
      answer = %{"answer" => answer, "reason" => "No"}
      assert {:error, error} = MishkaAutomation.answer_wait(card(ctx, run), answer, opts)
      assert unmarked(Exception.message(error)) =~ "Its workflow was archived"
    end

    drain()
    assert run(ctx, run).state == :waiting
    assert card(ctx, run).state == :open
  end

  test "an Undo within the minute loses nothing: the card is answered and the run goes on", ctx do
    workflow = asks!(ctx, "Old")
    run = run!(ctx, workflow)

    assert {:ok, %{state: :active}} =
             ctx |> archive!(workflow) |> PutBack.put_back(ctx.admin)

    minute_later(workflow)

    MishkaAutomation.answer_wait!(card(ctx, run), %{"answer" => "approved"}, ctx.opts)
    drain()
    assert run(ctx, run).state == :succeeded
  end

  test "the archive queues one job, for a minute later", ctx do
    workflow = asks!(ctx, "Old")
    before = DateTime.utc_now()
    archive!(ctx, workflow)

    assert [%{state: "scheduled", scheduled_at: at}] = queued(workflow.id)
    assert DateTime.diff(at, before) in 59..75
  end

  test "the question counts what ends, in two reads for any number of workflows", ctx do
    [one, two, idle] = for name <- ["One", "Two", "Idle"], do: asks!(ctx, name)
    for workflow <- [one, one, two], do: run!(ctx, workflow)

    assert Archived.said(Archived.ends([idle])) == ""

    {ends, tables} = queries(fn -> Archived.ends([one, two, idle]) end)
    assert ends == %{runs: 3, cards: 3}
    assert [_runs, _cards] = tables

    said = ends |> Archived.said() |> unmarked()
    assert said =~ "3 runs have not ended. They are stopped a minute after this"
    assert said =~ "3 of them wait for a person: their cards can't be answered any more."
  end

  test "the pages say it: the question, the card in the minute, and the card after it", ctx do
    workflow = asks!(ctx, "Old")
    run = run!(ctx, workflow)
    conns = for person <- people(ctx), do: log_in(build_conn_for_host(), person)

    for conn <- conns do
      {:ok, view, _html} = live(conn, "#{@root}/workflows/#{workflow.id}")
      render_async(view)
      view |> element("[data-testid=workflow-menu-archive]") |> render_click()
      assert unmarked(render(view)) =~ "1 of them waits for a person"
    end

    archive!(ctx, workflow)
    path = "#{@root}/decisions?card=#{card(ctx, run).id}"

    for conn <- conns,
        do: assert(read(conn, path) =~ "Its workflow was archived, so its run ends")

    minute_later(workflow)

    for conn <- conns do
      assert read(conn, path) =~ "Why: Its workflow was archived: Replaced"
      assert read(conn, "#{@root}/runs/#{run.id}") =~ "Why: Its workflow was archived: Replaced"
    end
  end

  test "a run it ended names who archived the workflow, as each reader may read it", ctx do
    [admin, master] = people(ctx)

    for {person, theirs, others} <- [
          {admin, master, "Stopped by #{People.display(admin)}"},
          {master, admin, "Stopped by A master"}
        ] do
      workflow = asks!(ctx, "Old #{person.id}")
      run = run!(ctx, workflow)

      MishkaAutomation.archive_workflow!(workflow, %{reason: "Replaced"},
        actor: person,
        tenant: ctx.site.id
      )

      minute_later(workflow)
      path = "#{@root}/runs/#{run.id}"
      assert read(log_in(build_conn_for_host(), person), path) =~ "You stopped it"
      html = read(log_in(build_conn_for_host(), theirs), path)
      assert html =~ others
      assert html =~ "Why: Its workflow was archived: Replaced"
    end
  end

  @rests "It is archived, so nothing here starts or changes it. Restore it first."

  # Two versions, one trigger of the builder's and one webhook of its own.
  defp on_shelf!(ctx, name) do
    workflow = asks!(ctx, name)
    webhook = %{workflow_id: workflow.id, type: "webhook", settings: %{"verify" => "hmac_sha256"}}
    trigger = MishkaAutomation.add_trigger!(webhook, ctx.opts)

    again =
      workflow
      |> Ash.Changeset.for_update(:publish, %{note: "Again"}, ctx.opts)
      |> Ash.update!()

    {again, trigger, archive!(ctx, again)}
  end

  test "its page's buttons rest and say why, and work again once it is restored", ctx do
    {_live, trigger, archived} = on_shelf!(ctx, "Old")

    resting = %{
      "" => ~w(lane-builder latest-try),
      "checks" => ~w(checks-add),
      "triggers" => ~w(triggers-add),
      "trust" => ~w(trust-lower trust-change-budget),
      "versions" => ~w(version-1-back),
      "settings" => ~w(settings-discard settings-save)
    }

    on_card = ~w(trigger-switch trigger-new-secret trigger-test trigger-edit trigger-remove)
    places = [{"triggers", "[data-testid=trigger-#{trigger.id}] ", on_card}]
    places = places ++ for {tab, buttons} <- resting, do: {tab, "", buttons}

    pages = fn ->
      for person <- people(ctx), {tab, place, buttons} <- places do
        conn = log_in(build_conn_for_host(), person)
        {:ok, view, _html} = live(conn, "#{@root}/workflows/#{archived.id}?tab=#{tab}")
        settled(view)
        {view, place, Enum.map(buttons, &"[data-testid=#{&1}]")}
      end
    end

    why = ~s([title="#{@rests}"])

    for {view, place, buttons} <- pages.(), button <- buttons do
      assert has_element?(view, "#{place}#{why} #{button}, #{place}#{button}#{why}"), button
      refute has_element?(view, "#{place}a#{button}[href]"), button
    end

    MishkaAutomation.unarchive_workflow!(archived, ctx.opts)

    for {view, place, buttons} <- pages.(), button <- buttons do
      assert has_element?(view, place <> button), button
      refute has_element?(view, why), button
      refute has_element?(view, "#{place}#{button}[disabled]"), button
    end
  end

  test "the actions behind those buttons refuse too, for a site's admin and a master", ctx do
    for person <- people(ctx) do
      {_live, trigger, archived} = on_shelf!(ctx, "Old #{person.id}")
      site_id = ctx.site.id
      triggers = "Its workflow is archived. Restore the workflow to change its triggers."
      itself = "It is archived, so it can't be changed. Bring it back first."
      add = %{workflow_id: archived.id, type: "signal", settings: %{"name" => "late"}}

      refused = [
        {triggers, Scope.create(Trigger, :add, add, person, site_id)},
        {triggers, Scope.update(trigger, :edit, %{dedupe: false}, person)},
        {triggers, Scope.update(trigger, :switch, %{on: false}, person)},
        {triggers, Scope.update(trigger, :new_secret, person)},
        {triggers, Scope.update(trigger, :remove, person)},
        {triggers, Scope.update(trigger, :bring_back, person)},
        {itself, Scope.update(archived, :lower_level, %{level: 1, reason: "Late"}, person)},
        {itself, Scope.update(archived, :update_settings, %{name: "Late"}, person)},
        {itself, Scope.update(archived, :control_memory, %{memory_at_once: 3}, person)}
      ]

      for {why, answer} <- refused do
        assert {:error, error} = answer
        assert unmarked(Exception.message(error)) =~ why
      end

      assert {:ok, %{__metadata__: %{signal: %{outcome: :failed, run_id: nil}}}} =
               Scope.update(trigger, :send_test, %{}, person)

      version = archived.live_version_id

      assert {:error, _the_state_machine} =
               Scope.update(archived, :restore, %{version_id: version}, person)

      assert {:ok, _back} = Scope.update(archived, :unarchive, person)
      assert {:ok, %{on: false}} = Scope.update(trigger, :switch, %{on: false}, person)
    end
  end

  test "its budget is set and changed by nobody and may be deleted, by a site's admin and a master",
       ctx do
    for person <- people(ctx) do
      {_live, _trigger, archived} = on_shelf!(ctx, "Old #{person.id}")
      site_id = ctx.site.id
      of_it = %{scope: :workflow, scope_id: archived.id, cap: 30}

      set = &Scope.create(Budget, :set, Map.put(of_it, :period, &1), person, site_id)

      assert {:error, error} = set.(:month)
      assert Exception.message(error) =~ "Restore it to set or change its budget."

      back = MishkaAutomation.unarchive_workflow!(archived, ctx.opts)
      assert {:ok, budget} = set.(:month)
      archive!(ctx, back)

      assert {:error, error} = Scope.update(budget, :change, %{cap: 40}, person)
      assert Exception.message(error) =~ "Restore it to set or change its budget."
      assert :ok = Scope.destroy(budget, :remove, person)
    end
  end

  test "New budget offers no archived workflow, and says why when one is sent", ctx do
    {_live, _trigger, archived} = on_shelf!(ctx, "Old")
    live = asks!(ctx, "Other")
    picker = "[id^=multi-select-trust-budget-form][id$=-workflow_ids]"

    for person <- people(ctx) do
      conn = log_in(build_conn_for_host(), person)
      {:ok, view, _html} = live(conn, "#{@root}/trust?tab=budgets")
      render_async(view)
      view |> element("[data-testid=trust-budget-new]") |> render_click()
      view |> element(picker) |> render_hook("relation_focus", %{"filter" => "workflow_ids"})

      assert has_element?(view, "#{picker} [role=option]", live.name)
      refute has_element?(view, "#{picker} [role=option]", archived.name)

      params = %{
        scope: :workflow,
        workflow_ids: [archived.id],
        amount: 30,
        period: :month,
        site_id: ctx.site.id
      }

      assert {:error, error} =
               MishkaAutomation.Trust.BudgetForm
               |> Ash.Changeset.for_create(:save, params, actor: person)
               |> Ash.create()

      assert Exception.message(error) =~ "The workflow is archived."
    end
  end

  test "its card of a start by hand says that it starts nothing until it is restored and turned on",
       ctx do
    {_live, _trigger, archived} = on_shelf!(ctx, "Old")
    conn = log_in(build_conn_for_host(), ctx.admin)
    path = "#{@root}/workflows/#{archived.id}?tab=triggers"

    assert read(conn, path) =~ "archived: it starts nothing"
    refute read(conn, path) =~ "always on"

    restored = MishkaAutomation.unarchive_workflow!(archived, ctx.opts)
    assert read(conn, path) =~ "paused: it starts nothing"
    refute read(conn, path) =~ "always on"

    MishkaAutomation.resume_workflow!(restored, ctx.opts)
    assert read(conn, path) =~ "always on"
  end

  test "a press on a page that was open when it was archived says why it did nothing", ctx do
    workflow = asks!(ctx, "Old")
    webhook = %{workflow_id: workflow.id, type: "webhook", settings: %{"verify" => "hmac_sha256"}}
    trigger = MishkaAutomation.add_trigger!(webhook, ctx.opts)
    conn = log_in(build_conn_for_host(), ctx.admin)
    {:ok, view, _html} = live(conn, "#{@root}/workflows/#{workflow.id}?tab=triggers")

    archive!(ctx, workflow)
    render(view)
    assert has_element?(view, ~s([title="#{@rests}"] [data-testid=triggers-add][disabled]))
    assert has_element?(view, "[data-testid=trigger-last]", "archived: it starts nothing")

    for event <- ~w(switch test) do
      view
      |> with_target("[data-testid=triggers-tab]")
      |> render_click(event, %{"id" => trigger.id})

      assert unmarked(render(view)) =~ "archived"
    end

    refute has_element?(view, "[data-role=gervaz-toast-undo]")
  end

  defp read(conn, path) do
    {:ok, view, _html} = live(conn, path)
    render_async(view)
    unmarked(render_async(view))
  end
end
