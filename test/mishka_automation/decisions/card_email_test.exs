# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.CardEmailTest do
  @moduledoc """
  #30, "Send cards to": a card and its reminders go by email too only when the site chose
  "Email" (`automation.cards.channels`), through the core's mail (`MishkaCmsCore.Mail`), one email
  for each person the card names.
  """

  # The engine runs: its Jido processes share the sandbox.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.Decisions.{Notices, Settings}
  alias MishkaCmsCore.Mail.Delivery

  setup :automation_site
  setup {Swoosh.TestAssertions, :set_swoosh_global}

  defp card!(ctx, more \\ %{}) do
    draft = %{
      "meta" => %{"name" => "Emails"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "ask",
          "group" => "main",
          "type" => "approval",
          "name" => "Ask",
          "settings" =>
            Map.merge(%{"prompt" => "Go?", "answered_by" => ["user:" <> ctx.admin.id]}, more)
        }
      ]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()

    ctx |> opts() |> MishkaAutomation.list_waits!() |> Enum.find(&(&1.run_id == run.id))
  end

  defp emails(ctx, purpose) do
    Delivery
    |> Ash.Query.filter(purpose == ^purpose)
    |> Ash.read!(authorize?: false, tenant: ctx.site.id)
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

  test "a site that sends cards by email emails the card and its reminder to its people", ctx do
    MishkaCmsCore.Settings.put(Settings.keys().channels, ["admin", "email"], site_id: ctx.site.id)
    ref = watch_telemetry([Notices.emailed_event()])

    card = card!(ctx)

    assert [email] = emails(ctx, "automation_card_new")
    assert email.recipient == to_string(ctx.admin.email)
    assert {email.about_resource, email.about_id} == {to_string(MishkaAutomation.Wait), card.id}

    wait_id = card.id

    assert_receive {[:mishka_cms, :automation_card, :emailed], ^ref, %{count: 1},
                    %{wait_id: ^wait_id, type: "automation:card:new"}}

    remind!(ctx, card)
    assert [_reminder] = emails(ctx, "automation_card_reminder")
  end

  test "a card whose words hold markup is told as text, in the bell and in the email", ctx do
    MishkaCmsCore.Settings.put(Settings.keys().channels, ["admin", "email"], site_id: ctx.site.id)

    text =
      ~s|<a href="https://evil.test">press</a> <img src="https://evil.test/b.png"> ![c](https://evil.test/c.png)|

    card = card!(ctx, %{"title" => text, "prompt" => "Go?"})
    assert [%{subject: subject}] = emails(ctx, "automation_card_new")
    assert_received {:email, %{subject: ^subject, html_body: html}}

    page = LazyHTML.from_fragment(html)
    assert LazyHTML.text(page) =~ "press"
    assert page |> LazyHTML.query("img") |> Enum.empty?()

    hrefs = page |> LazyHTML.query("a") |> LazyHTML.attribute("href")
    assert Enum.any?(hrefs, &(&1 =~ card.id))
    refute Enum.any?(hrefs, &(&1 =~ "evil.test"))

    drain()

    assert [%{body: body}] =
             MishkaCmsCore.Notify.Notification
             |> Ash.Query.filter(type == "automation:card:new")
             |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    assert body =~ "press"
  end

  test "the subject of an urgent card's email says so", ctx do
    MishkaCmsCore.Settings.put(Settings.keys().channels, ["admin", "email"], site_id: ctx.site.id)
    card!(ctx)
    card!(ctx, %{"urgent" => true})

    assert ctx |> emails("automation_card_new") |> Enum.map(& &1.subject) |> Enum.sort() ==
             ["A decision waits for you", "Urgent: a decision waits for you"]
  end

  test "a card that is given to a person emails that person, and so does one that is passed on when its time is over",
       ctx do
    MishkaCmsCore.Settings.put(Settings.keys().channels, ["admin", "email"], site_id: ctx.site.id)
    other = create_user_with_permissions!([], site_id: ctx.site.id)
    given = %{card!(ctx) | given_to_id: other.id}

    :ok = Notices.given(given, ctx.admin)
    assert [email] = emails(ctx, "automation_card_given")
    assert email.recipient == to_string(other.email)

    :ok = Notices.given(%{given | given_at: DateTime.utc_now()}, nil)
    assert [_given, _passed_on] = emails(ctx, "automation_card_given")
  end

  test "a site that sends cards only to the admin emails nobody", ctx do
    card = ctx |> card!() |> then(&remind!(ctx, &1))

    assert card.reminders_sent == 1
    assert emails(ctx, "automation_card_new") == []
    assert emails(ctx, "automation_card_reminder") == []
  end
end
