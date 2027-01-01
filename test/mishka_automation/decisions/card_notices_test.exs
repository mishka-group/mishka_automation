# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.CardNoticesTest do
  @moduledoc """
  #13, "the approver is notified": the bell (`MishkaCmsCore.Notify`) tells the people a card
  names, through `MishkaAutomation.Decisions.Notices`. A new card and its reminder reach every
  person the card names (by id, by role in the run's project, by permission) and nobody else; a
  card given to someone reaches that person only. A type the site turned off tells nobody, and a
  person who turned it off for themselves is skipped while the others are told. However many cards
  wait, a person gets one reminder of a site in the time of "Remind after"; it says how many wait, and goes
  once none does. The emails of the same notices are `card_email_test.exs`.
  """

  # The engine runs: its Jido processes share the sandbox.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.Decisions.{Notices, Settings}
  alias MishkaCmsCore.Mail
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
  defp card!(ctx),
    do:
      card!(ctx, [
        "user:" <> ctx.named.id,
        "role:publisher",
        "permission:admin:dashboard:automation:decision"
      ])

  defp card!(ctx, asked, name \\ "Ask", more \\ %{}) do
    draft = %{
      "meta" => %{"name" => "Notices"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "ask",
          "group" => "main",
          "type" => "approval",
          "name" => name,
          "settings" => Map.merge(%{"prompt" => "Go?", "answered_by" => asked}, more)
        }
      ]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()

    ctx |> opts() |> MishkaAutomation.list_waits!() |> Enum.find(&(&1.run_id == run.id))
  end

  defp remind!(ctx, card, now \\ ~U[2026-12-02 12:00:00Z]) do
    card
    |> Ash.Changeset.for_update(:remind, %{},
      tenant: ctx.site.id,
      authorize?: false,
      context: %{now: now, private: %{ash_oban?: true}}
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

  test "each notice of an urgent card begins with that word", ctx do
    card = card!(ctx, ["user:" <> ctx.named.id], "Ask", %{"urgent" => true})
    :ok = Notices.given(%{card | given_to_id: ctx.named.id}, ctx.admin)
    remind!(ctx, card)

    assert Notification
           |> Ash.Query.filter(user_id == ^ctx.named.id)
           |> Ash.read!(authorize?: false, tenant: ctx.site.id)
           |> Enum.map(& &1.title)
           |> Enum.sort() == [
             "Urgent: a card was given to you",
             "Urgent: a decision still waits for you",
             "Urgent: a decision waits for you"
           ]
  end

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

  test "once a card is answered its unread notices go, and a read one stays", ctx do
    other = card!(ctx)
    card = card!(ctx)

    {:ok, _given} =
      MishkaAutomation.Scope.update(card, :give, %{to_id: ctx.publisher.id}, ctx.admin)

    :ok = Notify.mark_all_read(ctx.named)

    {:ok, _answered} =
      MishkaAutomation.Scope.update(
        card,
        :answer,
        %{answer: %{"answer" => "approved"}},
        ctx.admin
      )

    assert told(ctx, card, "automation:card:new") == ids([ctx.named])
    assert told(ctx, card, "automation:card:given") == ids([])
    assert ctx.publisher.id in told(ctx, other, "automation:card:new")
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

  describe "many cards that wait" do
    # The clock is the wall's here, since a notification has the database's time.
    setup ctx do
      on_exit(fn -> Application.put_env(:mishka_cms_core, :env_test?, true) end)
      MishkaCmsCore.Settings.put(Settings.keys().quiet_hours, false, site_id: ctx.site.id)

      MishkaCmsCore.Settings.put(Settings.keys().channels, ["admin", "email"],
        site_id: ctx.site.id
      )

      first = card!(ctx, ["user:" <> ctx.named.id], "First")
      second = card!(ctx, ["user:" <> ctx.named.id, "user:" <> ctx.publisher.id], "Second")
      %{first: first, second: second, now: DateTime.utc_now()}
    end

    defp reminder(ctx, person) do
      Notification
      |> Ash.Query.filter(type == "automation:card:reminder" and user_id == ^person.id)
      |> Ash.read!(authorize?: false, tenant: ctx.site.id)
    end

    defp emailed(ctx, person) do
      Mail.Delivery
      |> Ash.Query.filter(purpose == "automation_card_reminder")
      |> Ash.read!(authorize?: false, tenant: ctx.site.id)
      |> Enum.count(&(&1.recipient == to_string(person.email)))
    end

    test "a person gets one reminder and one email of two cards; who had none gets theirs",
         ctx do
      assert remind!(ctx, ctx.first, ctx.now).reminders_sent == 1
      assert remind!(ctx, ctx.second, ctx.now).reminders_sent == 1

      assert [many] = reminder(ctx, ctx.named)
      assert many.title == "2 decisions wait for you"
      assert unmarked(many.body) == ctx.first.title <> " and others"
      assert many.link == "/admin/dashboard/automation/decisions"

      assert [one] = reminder(ctx, ctx.publisher)
      assert one.title == "A decision still waits for you"
      assert {one.body, one.link} == {ctx.second.title, Notices.card_path(ctx.second)}

      assert {emailed(ctx, ctx.named), emailed(ctx, ctx.publisher)} == {1, 1}
    end

    test "of 20 cards due together only the first tells a person, and only it takes the lock",
         ctx do
      more = for n <- 1..18, do: card!(ctx, ["user:" <> ctx.named.id], "Card #{n}")

      costs =
        for card <- [ctx.first, ctx.second | more] do
          {_card, sources} =
            MishkaAutomation.Test.Memory.queries_anywhere(fn ->
              assert remind!(ctx, card, ctx.now).reminders_sent == 1
            end)

          length(sources)
        end

      assert [_one] = reminder(ctx, ctx.named)
      assert emailed(ctx, ctx.named) == 1

      # The ones with nobody left to tell ask for less than the first, and each the same.
      assert [told, _the_publisher | quiet] = costs
      assert [quiet] = Enum.uniq(quiet)
      assert quiet < told
    end

    test "the emails go once the card's change is committed", ctx do
      repo = Application.fetch_env!(:mishka_cms_core, :repo)
      test = self()

      :telemetry.attach(
        "emailed-#{inspect(test)}",
        Notices.emailed_event(),
        fn _event, _count, _meta, _config -> send(test, {:in_change, repo.in_transaction?()}) end,
        nil
      )

      on_exit(fn -> :telemetry.detach("emailed-#{inspect(test)}") end)
      remind!(ctx, ctx.first, ctx.now)
      assert_received {:in_change, false}
    end

    test "a card given by hand reminds the person it goes to, from the start", ctx do
      MishkaCmsCore.Settings.put(Settings.keys().remind_most, 1, site_id: ctx.site.id)
      quiet = remind!(ctx, ctx.first, ctx.now)
      assert {quiet.reminders_sent, quiet.remind_at} == {1, nil}

      # Not one the card names, but one who may answer every card.
      other =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      {:ok, given} = MishkaAutomation.Scope.update(quiet, :give, %{to_id: other.id}, ctx.admin)

      assert given.reminders_sent == 0
      assert_in_delta DateTime.diff(given.remind_at, ctx.now, :minute), 30, 1

      remind!(ctx, given, given.remind_at)
      assert [_theirs] = reminder(ctx, other)
    end

    test "once the time is over the next card's reminder reaches the person", ctx do
      remind!(ctx, ctx.first, ctx.now)
      Notify.mark_all_read(ctx.named)
      remind!(ctx, ctx.second, DateTime.add(ctx.now, 31, :minute))
      assert [_first, _second] = reminder(ctx, ctx.named)
    end

    defp said(ctx, person),
      do: for(row <- reminder(ctx, person), do: {row.title, unmarked(row.body), row.link})

    # The database refuses each change of a row, and quotes the row's words and its person.
    defp quoting_refusal! do
      repo = Application.fetch_env!(:mishka_cms_core, :repo)

      for sql <- [
            """
            CREATE FUNCTION refuse_notice() RETURNS trigger LANGUAGE plpgsql AS
            $$ BEGIN RAISE EXCEPTION 'no % for %', NEW.body, NEW.user_id; END $$
            """,
            "CREATE TRIGGER refuse_notice BEFORE UPDATE ON cms_notifications FOR EACH ROW EXECUTE FUNCTION refuse_notice()"
          ],
          do: Ecto.Adapters.SQL.query!(repo, sql)
    end

    defp answer!(ctx, card) do
      {:ok, _answered} =
        MishkaAutomation.Scope.update(
          card,
          :answer,
          %{answer: %{"answer" => "approved"}},
          ctx.named
        )
    end

    test "the next reminder takes the place of an unread one", ctx do
      remind!(ctx, ctx.first, ctx.now)
      remind!(ctx, ctx.second, DateTime.add(ctx.now, 31, :minute))
      assert [_one] = reminder(ctx, ctx.named)
    end

    test "a reminder says how many wait after each answer, then goes", ctx do
      third = card!(ctx, ["user:" <> ctx.named.id], "Third")
      remind!(ctx, ctx.first, ctx.now)
      remind!(ctx, ctx.second, ctx.now)

      deck = "/admin/dashboard/automation/decisions"
      assert said(ctx, ctx.named) == [{"3 decisions wait for you", "First and others", deck}]

      one = {"A decision still waits for you", "Second", Notices.card_path(ctx.second)}
      assert said(ctx, ctx.publisher) == [one]

      answer!(ctx, ctx.first)
      assert said(ctx, ctx.named) == [{"2 decisions wait for you", "Second and others", deck}]

      answer!(ctx, third)
      assert said(ctx, ctx.named) == [one]
      assert said(ctx, ctx.publisher) == [one]

      answer!(ctx, ctx.second)
      assert {said(ctx, ctx.named), said(ctx, ctx.publisher)} == {[], []}
    end

    test "a reminder that was read stays as it is once its card is answered", ctx do
      remind!(ctx, ctx.second, ctx.now)
      :ok = Notify.mark_all_read(ctx.publisher)
      answer!(ctx, ctx.second)
      assert [%{title: "A decision still waits for you"}] = reminder(ctx, ctx.publisher)

      assert [%{title: "A decision still waits for you", body: "First"}] =
               reminder(ctx, ctx.named)
    end

    test "a refusal is one line in the log, without a card's title", ctx do
      remind!(ctx, ctx.first, ctx.now)
      quoting_refusal!()
      log = ExUnit.CaptureLog.capture_log(fn -> answer!(ctx, ctx.first) end)

      assert [_before, line] = String.split(log, "The unread reminders could not be settled: ")
      assert line =~ "Postgrex.Error raise_exception"
      refute log =~ "Second"
      refute log =~ ctx.named.id
      assert [{"2 decisions wait for you", "First and others", _deck}] = said(ctx, ctx.named)
    end

    test "with nobody reminded an answer costs one read more", ctx do
      {_done, sources} =
        MishkaAutomation.Test.Memory.queries_anywhere(fn ->
          Notices.settle_reminders(ctx.site.id)
        end)

      assert [_one] = sources
    end

    test "a reminder the bell has yet to write counts too", ctx do
      # Outside of tests the core writes a notification in a job.
      Application.put_env(:mishka_cms_core, :env_test?, false)
      remind!(ctx, ctx.first, ctx.now)
      remind!(ctx, ctx.second, ctx.now)
      Application.put_env(:mishka_cms_core, :env_test?, true)
      assert reminder(ctx, ctx.named) == []

      assert %{failure: 0} = Oban.drain_queue(queue: :notify)
      assert [_one] = reminder(ctx, ctx.named)
      assert [_one] = reminder(ctx, ctx.publisher)
    end

    test "a reminder of another site holds none of this one's", ctx do
      master = create_user_with_permissions!(["*"])
      card = card!(ctx, ["user:" <> master.id], "For a master")

      {:ok, _delivered} =
        Notify.deliver(%{type: "automation:card:reminder", title: "A decision still waits"},
          users: [master.id],
          site_id: create_site!().id
        )

      remind!(ctx, card, ctx.now)
      assert [_here] = reminder(ctx, master)
      assert reminder(ctx, ctx.stranger) == []
    end

    test "a reminder costs the same queries for three people as for one", ctx do
      cost = fn card ->
        {_card, sources} =
          MishkaAutomation.Test.Memory.queries_anywhere(fn -> remind!(ctx, card, ctx.now) end)

        length(sources)
      end

      MishkaCmsCore.Settings.put(Settings.keys().channels, ["admin"], site_id: ctx.site.id)

      [one | three] =
        for _person <- 1..4,
            do: "user:" <> create_user_with_permissions!([@reader], site_id: ctx.site.id).id

      cards = [card!(ctx, [one], "One"), card!(ctx, three, "Three")]
      # The rows are the core's job, which reads each person it writes for.
      Application.put_env(:mishka_cms_core, :env_test?, false)
      assert [same, same] = Enum.map(cards, cost)
    end
  end
end
