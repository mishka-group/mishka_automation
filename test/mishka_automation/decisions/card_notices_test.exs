# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.CardNoticesTest do
  @moduledoc """
  #13, "the approver is notified": the bell (`MishkaCmsCore.Notify`) tells the people a card
  names, through `MishkaAutomation.Decisions.Notices`. A new card and its reminder reach every
  person the card names (by id, by role in the run's project, by permission) and nobody else; a
  card given to someone reaches that person only. A type the site turned off tells nobody, and a
  person who turned it off for themselves is skipped while the others are told. The emails of the
  same notices are `card_email_test.exs`.
  """

  # The engine runs: its Jido processes share the sandbox.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaCmsCore.Notify
  alias MishkaCmsCore.Notify.Notification

  @reader "admin:dashboard:automation:workflow"

  setup :automation_site

  setup ctx do
    named = create_user_with_permissions!([@reader], site_id: ctx.site.id)
    publisher = create_user_with_permissions!([@reader], site_id: ctx.site.id)

    auditor =
      create_user_with_permissions!(["admin:dashboard:automation:decision"], site_id: ctx.site.id)

    {:ok, _member} =
      MishkaAutomation.add_member(
        %{project_id: ctx.project.id, user_id: publisher.id, role: :publisher},
        opts(ctx)
      )

    %{
      named: named,
      publisher: publisher,
      auditor: auditor,
      outsider: create_user_with_permissions!([@reader], site_id: ctx.site.id),
      stranger: create_user_with_permissions!([@reader], site_id: create_site!().id)
    }
  end

  # A card that names a person, the publishers of its project (the admin made the project, so is
  # one) and the holders of the Decisions permission.
  defp card!(ctx) do
    asked = [
      "user:" <> ctx.named.id,
      "role:publisher",
      "permission:admin:dashboard:automation:decision"
    ]

    draft = %{
      "meta" => %{"name" => "Notices"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "ask",
          "group" => "main",
          "type" => "approval",
          "name" => "Ask",
          "settings" => %{"prompt" => "Go?", "answered_by" => asked}
        }
      ]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()

    ctx |> opts() |> MishkaAutomation.list_waits!() |> Enum.find(&(&1.run_id == run.id))
  end

  defp remind!(ctx, card) do
    card
    |> Ash.Changeset.for_update(:remind, %{},
      tenant: ctx.site.id,
      authorize?: false,
      context: %{now: ~U[2026-12-02 12:00:00Z], private: %{ash_oban?: true}}
    )
    |> Ash.update!()
  end

  # The bell's tones of the notices about `card` of one type.
  defp tones(ctx, card, type) do
    Notification
    |> Ash.Query.filter(type == ^type and metadata["wait_id"] == ^card.id)
    |> Ash.read!(authorize?: false, tenant: ctx.site.id)
    |> MapSet.new(& &1.severity)
  end

  # Who the bell told about `card`, by the type of the notice.
  defp told(ctx, card, type) do
    Notification
    |> Ash.Query.filter(type == ^type and metadata["wait_id"] == ^card.id)
    |> Ash.read!(authorize?: false, tenant: ctx.site.id)
    |> MapSet.new(& &1.user_id)
  end

  defp ids(people), do: MapSet.new(people, & &1.id)

  test "a new card and its reminder tell every person it names, and nobody else, in amber",
       ctx do
    card = card!(ctx)
    asked = ids([ctx.named, ctx.publisher, ctx.admin, ctx.auditor])

    assert told(ctx, card, "automation:card:new") == asked

    [notice] =
      Notification
      |> Ash.Query.filter(type == "automation:card:new" and user_id == ^ctx.named.id)
      |> Ash.read!(authorize?: false, tenant: ctx.site.id)

    assert notice.link == MishkaAutomation.Decisions.Notices.card_path(card)
    assert notice.body == card.title

    remind!(ctx, card)
    assert told(ctx, card, "automation:card:reminder") == asked

    for type <- ~w(automation:card:new automation:card:reminder),
        do: assert(tones(ctx, card, type) == MapSet.new([:warn]))

    for nobody <- [ctx.outsider, ctx.stranger] do
      refute Notification
             |> Ash.Query.filter(user_id == ^nobody.id)
             |> Ash.exists?(authorize?: false)
    end
  end

  test "a card given to someone tells that person only, not the giver", ctx do
    card = card!(ctx)

    {:ok, _given} =
      MishkaAutomation.Scope.update(
        card,
        :give,
        %{to_id: ctx.publisher.id, note: "Yours"},
        ctx.admin
      )

    assert told(ctx, card, "automation:card:given") == ids([ctx.publisher])
    assert tones(ctx, card, "automation:card:given") == MapSet.new([:warn])
  end

  test "a type the site turned off tells nobody; a person who turned it off is skipped", ctx do
    {:ok, false} =
      MishkaCmsCore.Settings.put(Notify.setting_key("automation:card:new"), false,
        site_id: ctx.site.id
      )

    {:ok, false} =
      MishkaCmsCore.Settings.put_user(
        Notify.user_setting_key("automation:card:reminder"),
        false,
        ctx.named.id
      )

    card = card!(ctx)
    assert told(ctx, card, "automation:card:new") == MapSet.new()

    remind!(ctx, card)

    assert told(ctx, card, "automation:card:reminder") ==
             ids([ctx.publisher, ctx.admin, ctx.auditor])
  end
end
