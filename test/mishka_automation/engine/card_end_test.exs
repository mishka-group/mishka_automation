# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.CardEndTest do
  @moduledoc """
  #30, "When it ends": a card nobody answered in time stops its run unless the workflow (its
  `card_then`) or the site (`automation.cards.on_end`) says to ask the next person in the list or
  the owner of the workflow. Then the card goes to that person with a new end time, its run keeps
  waiting, and the journal says so; with nobody left to ask, it ends and the run stops.
  """

  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Decisions.{People, Settings}

  @workflow "admin:dashboard:automation:workflow"

  setup do
    site = create_site!()
    owner = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!(%{name: "Ends"}, actor: owner, tenant: site.id)

    publishers =
      for _n <- 1..2 do
        publisher = create_user_with_permissions!([@workflow], site_id: site.id)

        MishkaAutomation.add_member!(
          %{project_id: project.id, user_id: publisher.id, role: :publisher},
          actor: owner,
          tenant: site.id
        )

        publisher
      end

    %{site: site, owner: owner, project: project, publishers: publishers}
  end

  defp engine(ctx),
    do: [tenant: ctx.site.id, context: %{private: %{ash_oban?: true}}, authorize?: false]

  defp run!(ctx, extra) do
    draft = %{
      "meta" => %{"name" => "Ends"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "ask_group", "name" => "Ask"}],
      "steps" => [
        %{
          "id" => "ask",
          "group" => "ask_group",
          "type" => "approval",
          "name" => "Ask the editor",
          "settings" => %{"prompt" => "Go?", "answered_by" => ["role:publisher"]}
        }
      ]
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> Map.merge(extra)
      |> published_workflow!(opts(ctx, ctx.owner))

    run = start_run!(%{workflow_id: workflow.id}, opts(ctx, ctx.owner))
    drain()
    run
  end

  defp card(ctx, run),
    do:
      ctx
      |> opts(ctx.owner)
      |> MishkaAutomation.list_waits!()
      |> Enum.find(&(&1.run_id == run.id))

  defp expire!(ctx, wait),
    do: wait |> Ash.Changeset.for_update(:expire, %{}, engine(ctx)) |> Ash.update!()

  defp reload(ctx, run), do: MishkaAutomation.get_run!(run.id, opts(ctx, ctx.owner))

  test "the owner's workflow: an ended card goes to its owner with a new end time", ctx do
    run = run!(ctx, %{card_then: "owner"})
    card = card(ctx, run)
    span = DateTime.diff(card.until, card.inserted_at)

    ref =
      watch_telemetry([[:mishka_cms, :automation_card, :passed_on]])

    passed = expire!(ctx, card)

    assert passed.state == :open
    assert passed.given_to_id == ctx.owner.id
    assert_in_delta DateTime.diff(passed.until, DateTime.utc_now()), span, 60
    assert "user:#{ctx.owner.id}" in passed.decision["answered_by"]

    owner_id = ctx.owner.id

    assert_received {[:mishka_cms, :automation_card, :passed_on], ^ref, %{count: 1},
                     %{to_id: ^owner_id, rule: "owner"}}

    drain()
    assert reload(ctx, run).state == :waiting

    line = run.id |> MishkaAutomation.run_journal!(opts(ctx, ctx.owner)) |> List.last()
    assert line.kind == "card_passed"

    assert unmarked(line.message) =~
             "it went to #{MishkaAutomation.People.display(ctx.owner)}, until"

    ended = expire!(ctx, passed)
    assert ended.state == :expired
    drain()
    assert reload(ctx, run).state == :cancelled
  end

  test "the line of a card that went to a master names them to whoever may read masters", ctx do
    master = create_user_with_permissions!(["*"])
    acting = MishkaCmsCore.Accounts.AdminSite.acting(master, ctx.site.id)
    run = run!(%{ctx | owner: acting}, %{card_then: "owner"})
    assert expire!(ctx, card(ctx, run)).given_to_id == master.id

    journal = &(run.id |> MishkaAutomation.run_journal!(opts(ctx, &1)) |> List.last())
    line = journal.(ctx.owner)
    assert unmarked(line.message) =~ "it went to A master, until"

    name = MishkaAutomation.People.display(master)

    for {reader, who} <- [{ctx.owner, "A master"}, {acting, name}] do
      assert [read] = MishkaAutomation.People.named_lines([line], reader)
      assert unmarked(read.message) =~ "it went to #{who}, until"
    end

    # The card's own title may say the same words: only who it went to is named.
    titled = %{line | message: "A master: " <> line.message}

    assert [%{message: "A master: " <> rest}] =
             MishkaAutomation.People.named_lines([titled], acting)

    assert unmarked(rest) =~ "it went to #{name}, until"
  end

  test "a card that ran out of reminders reminds again for the person it goes to", ctx do
    MishkaCmsCore.Settings.put(Settings.keys().remind_most, 1, site_id: ctx.site.id)
    run = run!(ctx, %{card_then: "owner"})

    quiet =
      ctx
      |> card(run)
      |> Ash.Changeset.for_update(:remind, %{},
        tenant: ctx.site.id,
        authorize?: false,
        context: %{now: ~U[2026-12-02 12:00:00Z], private: %{ash_oban?: true}}
      )
      |> Ash.update!()

    assert {quiet.reminders_sent, quiet.remind_at} == {1, nil}

    # By email too, which reads the same people.
    MishkaCmsCore.Settings.put(Settings.keys().channels, ["admin", "email"], site_id: ctx.site.id)

    ref = watch_telemetry([MishkaAutomation.Decisions.Notices.emailed_event()])
    passed = expire!(ctx, quiet)
    assert passed.reminders_sent == 0
    assert passed.remind_at

    assert_received {_event, ^ref, %{count: 1}, %{type: "automation:card:given"}}
  end

  test "a card given on is reminded when its workflow says", ctx do
    MishkaCmsCore.Settings.put(Settings.keys().remind_after, 120, site_id: ctx.site.id)
    run = run!(ctx, %{card_then: "owner"})

    run.workflow_id
    |> MishkaAutomation.get_workflow!(opts(ctx, ctx.owner))
    |> MishkaAutomation.update_workflow_settings!(
      %{remind_after_minutes: 15},
      opts(ctx, ctx.owner)
    )

    passed = expire!(ctx, card(ctx, run))

    assert passed.given_to_id == ctx.owner.id
    assert_in_delta DateTime.diff(passed.remind_at, DateTime.utc_now()), 15 * 60, 60
  end

  test "the site's next person: an ended card goes down the list, then ends", ctx do
    MishkaCmsCore.Settings.put(Settings.keys().on_end, "next", site_id: ctx.site.id)
    run = run!(ctx, %{})
    card = card(ctx, run)
    people = card |> People.may_answer() |> Enum.map(& &1.id)
    assert [_, _ | _] = people

    walked =
      Enum.map(people, fn _person ->
        wait = Ash.get!(MishkaAutomation.Wait, card.id, opts(ctx, ctx.owner))
        expire!(ctx, wait).given_to_id
      end)

    assert walked == people

    last = Ash.get!(MishkaAutomation.Wait, card.id, opts(ctx, ctx.owner))
    assert expire!(ctx, last).state == :expired
    drain()
    assert reload(ctx, run).state == :cancelled
  end

  test "a workflow that says stop stops, whatever the site says", ctx do
    MishkaCmsCore.Settings.put(Settings.keys().on_end, "stop", site_id: ctx.site.id)
    run = run!(ctx, %{card_then: "stop"})

    assert expire!(ctx, card(ctx, run)).state == :expired
    drain()
    assert reload(ctx, run).state == :cancelled
  end
end
