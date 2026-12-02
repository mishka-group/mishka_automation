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

  use MishkaAutomation.DataCase, async: false

  import MishkaAutomation.Test.Engine, only: [drain: 0]

  alias MishkaAutomation.Decisions.{People, Settings}

  @workflow "admin:dashboard:automation:workflow"

  setup do
    site = create_site!()
    owner = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Ends"}, actor: owner, tenant: site.id)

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

  defp opts(ctx), do: [actor: ctx.owner, tenant: ctx.site.id]

  defp engine(ctx),
    do: [tenant: ctx.site.id, context: %{private: %{ash_oban?: true}}, authorize?: false]

  defp run!(ctx, extra) do
    draft = %{
      "meta" => %{"name" => "Ends"},
      "trigger" => %{"type" => "manual"},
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
      |> MishkaAutomation.create_workflow!(opts(ctx))
      |> MishkaAutomation.publish_workflow!(opts(ctx))

    run = MishkaAutomation.start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()
    run
  end

  defp card(ctx, run),
    do:
      ctx
      |> opts()
      |> MishkaAutomation.list_waits!()
      |> Enum.find(&(&1.run_id == run.id))

  defp expire!(ctx, wait),
    do: wait |> Ash.Changeset.for_update(:expire, %{}, engine(ctx)) |> Ash.update!()

  defp reload(ctx, run), do: MishkaAutomation.get_run!(run.id, opts(ctx))

  test "the owner's workflow: an ended card goes to its owner with a new end time", ctx do
    run = run!(ctx, %{card_then: "owner"})
    card = card(ctx, run)
    span = DateTime.diff(card.until, card.inserted_at)

    ref =
      :telemetry_test.attach_event_handlers(self(), [[:mishka_cms, :automation_card, :passed_on]])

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

    line = run.id |> MishkaAutomation.run_journal!(opts(ctx)) |> List.last()
    assert line.kind == "card_passed"
    assert line.message =~ to_string(ctx.owner.email)

    ended = expire!(ctx, passed)
    assert ended.state == :expired
    drain()
    assert reload(ctx, run).state == :cancelled
  end

  test "the site's next person: an ended card goes down the list, then ends", ctx do
    MishkaCmsCore.Settings.put(Settings.keys().on_end, "next", site_id: ctx.site.id)
    run = run!(ctx, %{})
    card = card(ctx, run)
    people = card |> People.may_answer() |> Enum.map(& &1.id)
    assert [_, _ | _] = people

    walked =
      Enum.map(people, fn _person ->
        wait = Ash.get!(MishkaAutomation.Wait, card.id, opts(ctx))
        expire!(ctx, wait).given_to_id
      end)

    assert walked == people

    last = Ash.get!(MishkaAutomation.Wait, card.id, opts(ctx))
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
