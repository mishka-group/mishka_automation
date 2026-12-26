# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.RemindTest do
  # The engine runs: its Jido processes share the sandbox.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Decisions.Settings
  alias MishkaAutomation.Hooks.CardSettings
  alias MishkaCmsCore.Sidebar.Counts

  @workflow "admin:dashboard:automation:workflow"

  setup :automation_site

  setup %{site: site, admin: admin, project: project} do
    runner = create_user_with_permissions!([@workflow], site_id: site.id)

    MishkaAutomation.add_member!(%{project_id: project.id, user_id: runner.id, role: :runner},
      actor: admin,
      tenant: site.id
    )

    draft = %{
      "meta" => %{"name" => "Reminders"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "ask",
          "group" => "main",
          "type" => "approval",
          "name" => "Ask",
          "settings" => %{"prompt" => "Go?", "answered_by" => ["user:" <> admin.id]}
        }
      ]
    }

    workflow =
      %{project_id: project.id, draft: draft}
      |> published_workflow!(actor: admin, tenant: site.id)

    start_run!(%{workflow_id: workflow.id}, actor: runner, tenant: site.id)
    drain()
    {:ok, [card]} = MishkaAutomation.deck_waiting(actor: admin, tenant: site.id)

    %{card: card, workflow: workflow}
  end

  defp remind!(ctx, card, now) do
    card
    |> Ash.Changeset.for_update(:remind, %{},
      tenant: ctx.site.id,
      authorize?: false,
      context: %{now: now, private: %{ash_oban?: true}}
    )
    |> Ash.update!()
  end

  test "a reminder is sent and the next one set; the quiet hours hold it, not the end", ctx do
    ref =
      watch_telemetry([
        [:mishka_cms, :automation_card, :reminded],
        [:mishka_cms, :automation_card, :held]
      ])

    day = ~U[2026-12-02 12:00:00Z]
    sent = remind!(ctx, ctx.card, day)

    assert sent.reminders_sent == 1
    next = DateTime.add(day, 2 * Settings.get().remind_after, :minute)
    assert DateTime.compare(sent.remind_at, next) == :eq
    assert_receive {[:mishka_cms, :automation_card, :reminded], ^ref, %{sent: 1}, _meta}

    night = ~U[2026-12-02 23:30:00Z]
    held = remind!(ctx, sent, night)

    assert held.reminders_sent == 1
    assert DateTime.compare(held.remind_at, ~U[2026-12-03 07:00:00Z]) == :eq
    assert held.until == ctx.card.until
    assert_receive {[:mishka_cms, :automation_card, :held], ^ref, %{count: 1}, _meta}
  end

  test "the quiet hours are the night of the site's time zone", ctx do
    MishkaCmsCore.Settings.put(MishkaAutomation.Triggers.Defaults.key("timezone"), "Asia/Tokyo",
      site_id: ctx.site.id
    )

    morning_there = remind!(ctx, ctx.card, ~U[2026-12-02 23:30:00Z])
    assert morning_there.reminders_sent == 1

    night_there = remind!(ctx, morning_there, ~U[2026-12-03 14:00:00Z])
    assert night_there.reminders_sent == 1
    assert DateTime.compare(night_there.remind_at, ~U[2026-12-03 22:00:00Z]) == :eq
  end

  # The card's reminders, each at the time the one before set: what each left.
  defp remind_all!(ctx, card, first) do
    Stream.unfold({card, first}, fn
      {_card, nil} -> nil
      {card, at} -> ctx |> remind!(card, at) |> then(&{&1, {&1, &1.remind_at}})
    end)
    |> Enum.map(&{&1.reminders_sent, &1.remind_at && DateTime.truncate(&1.remind_at, :second)})
  end

  test "a card reminds three times, each later than the one before, then is quiet", ctx do
    assert remind_all!(ctx, ctx.card, ~U[2026-12-02 12:30:00Z]) == [
             {1, ~U[2026-12-02 13:30:00Z]},
             {2, ~U[2026-12-02 15:30:00Z]},
             {3, nil}
           ]
  end

  test "a site that reminds once sets no second one", ctx do
    MishkaCmsCore.Settings.put(Settings.keys().remind_most, 1, site_id: ctx.site.id)
    assert remind_all!(ctx, ctx.card, ~U[2026-12-02 12:30:00Z]) == [{1, nil}]
  end

  test "a card that had its reminders already sends nothing and is not looked at again", ctx do
    MishkaCmsCore.Settings.put(Settings.keys().remind_most, 5, site_id: ctx.site.id)

    due =
      for at <- [~U[2026-12-02 12:30:00Z], ~U[2026-12-02 13:30:00Z], ~U[2026-12-02 15:30:00Z]],
          reduce: ctx.card,
          do: (card -> remind!(ctx, card, at))

    assert {due.reminders_sent, due.remind_at != nil} == {3, true}

    MishkaCmsCore.Settings.put(Settings.keys().remind_most, 3, site_id: ctx.site.id)

    ref =
      watch_telemetry([
        [:mishka_cms, :automation_card, :reminded],
        [:mishka_cms, :automation_card, :reminders_ended]
      ])

    # In the quiet hours too: there is nothing to hold.
    ended = remind!(ctx, due, ~U[2026-12-02 23:30:00Z])

    assert {ended.reminders_sent, ended.remind_at} == {3, nil}
    assert ended.until == ctx.card.until
    assert_received {[:mishka_cms, :automation_card, :reminders_ended], ^ref, %{sent: 3}, _meta}
    refute_received {[:mishka_cms, :automation_card, :reminded], ^ref, _sent, _meta}
  end

  test "the next reminder comes when the card's workflow says, or never", ctx do
    MishkaAutomation.update_workflow_settings!(ctx.workflow, %{remind_after_minutes: 15},
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    day = ~U[2026-12-02 12:00:00Z]
    sent = remind!(ctx, ctx.card, day)

    assert remind_all!(ctx, sent, sent.remind_at) == [{2, ~U[2026-12-02 13:30:00Z]}, {3, nil}]
    assert DateTime.compare(sent.remind_at, ~U[2026-12-02 12:30:00Z]) == :eq

    MishkaAutomation.update_workflow_settings!(ctx.workflow, %{remind_after_minutes: 0},
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    never = remind!(ctx, sent, ~U[2026-12-02 12:30:00Z])
    assert {never.reminders_sent, never.remind_at} == {1, nil}
  end

  test "the menu count follows the open cards of the site", ctx do
    assert %{"automation.decisions" => {1, :attention}} = Counts.for_viewer(ctx.site.id)

    {:ok, _} =
      MishkaAutomation.answer_wait(ctx.card, %{"answer" => "approved"},
        actor: ctx.admin,
        tenant: ctx.site.id
      )

    assert Counts.for_viewer(ctx.site.id)["automation.decisions"] in [nil, {0, :plain}]
  end

  test "a node that starts counts every site's open cards for the menu once Oban runs", ctx do
    site_id = ctx.site.id

    assert %{cron: "@reboot"} =
             MishkaAutomation.Wait
             |> AshOban.Info.oban_scheduled_actions()
             |> Enum.find(&(&1.name == :count_cards))

    Counts.put("automation.decisions", 0, :plain, site_id)
    ref = watch_telemetry([[:mishka_cms, :automation_card, :counted]])

    assert :ok =
             Oban.Testing.perform_job(MishkaAutomation.Engine.Workers.CountCards, %{},
               repo: Application.fetch_env!(:mishka_cms_core, :repo)
             )

    assert_receive {[:mishka_cms, :automation_card, :counted], ^ref, %{waiting: 1},
                    %{site_id: ^site_id}}

    assert Counts.for_viewer(site_id)["automation.decisions"] == {1, :attention}
  end

  test "a cancelled run's card leaves the menu count once the cancel commits", ctx do
    ref = watch_telemetry([[:mishka_cms, :automation_card, :counted]])
    site_id = ctx.site.id
    run = MishkaAutomation.get_run!(ctx.card.run_id, actor: ctx.admin, tenant: site_id)

    MishkaAutomation.cancel_run!(run, actor: ctx.admin, tenant: site_id)

    assert_receive {[:mishka_cms, :automation_card, :counted], ^ref, %{waiting: 0},
                    %{site_id: ^site_id}}

    assert Counts.for_viewer(site_id)["automation.decisions"] == {0, :plain}
  end

  test "the card settings are registered for the Settings page, with their checks" do
    own = MishkaCmsCore.Notify.user_setting_key(Settings.chat_pref())
    keys = CardSettings.definitions() |> Enum.map(& &1.key) |> MapSet.new()

    assert keys == MapSet.new([own | Map.values(Settings.keys())])
    assert CardSettings.channels?(["admin", "email"])
    refute CardSettings.channels?([])
    assert CardSettings.channels?(["admin", "chat"])
    refute CardSettings.channels?(["fax"])
    assert Settings.defaults().ends_after == 24
    assert Settings.defaults().remind_most == 3
    assert Settings.get(nil, nil) == Settings.get()

    assert %{ends_after: 1, remind_after: 15} =
             Settings.get(nil, %{card_wait_hours: 1, remind_after_minutes: 15})

    assert %{remind_after: 30} =
             Settings.get(nil, %{card_wait_hours: 4, remind_after_minutes: nil})
  end
end
