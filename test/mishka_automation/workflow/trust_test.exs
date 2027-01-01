# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.TrustTest do
  @moduledoc """
  A workflow's level is earned (#37, #56): the evidence is read from its runs since its last level
  change, a publisher asks a person who may raise it (a level card on Decisions), the gate's lines
  a person records are put on record, and the card's answer raises it (with the evidence kept in
  the ledger) or refuses it. Only a master or the site's owner raises; a raise ends and drops back
  by itself; a saved draft never moves the level; one site never touches another's.
  """
  use MishkaAutomation.Test.Case, async: true

  require Ash.Query

  alias MishkaAutomation.{LevelChange, RunEvent, Scope, Wait, Workflow}
  alias MishkaAutomation.Test.Receipts
  alias MishkaAutomation.Trust.AnswerNotice
  alias MishkaAutomation.Workflow.{RaiseBack, Trust}

  doctest MishkaAutomation.Workflow.Trust

  @reader ["admin:dashboard:automation:workflow"]
  @lines ~w(scope failures silent undo)

  setup do
    %{site: site, admin: admin, project: project, workflow: workflow} = live_workflow()
    publisher = create_user_with_permissions!(@reader, site_id: site.id)

    {:ok, _member} =
      MishkaAutomation.add_member(
        %{project_id: project.id, user_id: publisher.id, role: :publisher},
        actor: admin,
        tenant: site.id
      )

    %{
      site: site,
      admin: admin,
      project: project,
      workflow: workflow,
      publisher: publisher,
      viewer: create_user_with_permissions!(@reader, site_id: site.id),
      master: create_user_with_permissions!(["admin:dashboard:*"])
    }
  end

  # Runs of `workflow` from now on, oldest first, each a microsecond after the one before, ended as
  # `line` says (`?g` succeeded, `?w` succeeded with a warning, `?r` failed, `?x` cancelled, `?s` a
  # sandbox run that succeeded).
  defp ran!(workflow, line) do
    repo = AshPostgres.DataLayer.Info.repo(Workflow, :mutate)
    letters = String.to_charlist(line)
    first = next_number(repo, workflow)

    letters
    |> Enum.with_index()
    |> Enum.each(fn {letter, index} ->
      {state, sandbox} = run_state(letter)

      repo.query!(
        """
        INSERT INTO mishka_automation_runs (site_id, workflow_id, state, sandbox, number, warned, inserted_at, updated_at)
        VALUES ($1, $2, $3, $4, $5, $7, (clock_timestamp() AT TIME ZONE 'UTC') + make_interval(secs => $6),
                (clock_timestamp() AT TIME ZONE 'UTC') + make_interval(secs => $6))
        """,
        [
          Ecto.UUID.dump!(workflow.site_id),
          Ecto.UUID.dump!(workflow.id),
          state,
          sandbox,
          first + index,
          index / 1_000_000,
          letter == ?w
        ]
      )
    end)

    workflow
  end

  defp next_number(repo, workflow) do
    %{rows: [[number]]} =
      repo.query!(
        "SELECT COALESCE(max(number), 0) + 1 FROM mishka_automation_runs WHERE workflow_id = $1",
        [Ecto.UUID.dump!(workflow.id)]
      )

    number
  end

  defp run_state(?g), do: {"succeeded", false}
  defp run_state(?w), do: {"succeeded", false}
  defp run_state(?r), do: {"failed", false}
  defp run_state(?x), do: {"cancelled", false}
  defp run_state(?s), do: {"succeeded", true}

  defp loaded(workflow, ctx),
    do:
      Ash.load!(workflow, [:evidence, :shown_state, :open_request_id],
        actor: ctx.admin,
        tenant: ctx.site.id
      )

  # A workflow whose record holds the rule (`Trust.rule/0`, a few runs in tests): its runs at its
  # level, every one finished well.
  defp earned(ctx) do
    ran!(ctx.workflow, String.duplicate("g", Trust.rule(nil).runs))
  end

  defp ask!(ctx, asker \\ nil) do
    asker = asker || ctx.publisher

    {:ok, _workflow} =
      Scope.update(
        fresh(ctx),
        :ask_level,
        %{to_id: ctx.admin.id, reason: "Weeks without a wrong action."},
        asker
      )

    request(ctx)
  end

  defp request(ctx) do
    Wait
    |> Ash.Query.filter(workflow_id == ^ctx.workflow.id and purpose == :level)
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    |> List.first()
  end

  defp fresh(ctx), do: Ash.get!(Workflow, ctx.workflow.id, tenant: ctx.site.id, authorize?: false)

  defp record_all!(card, person) do
    card =
      Enum.reduce(@lines, card, fn line, card ->
        {:ok, put} =
          Scope.update(card, :put_evidence, %{line: line, text: "Seen on run #12."}, person)

        put
      end)

    until = DateTime.add(DateTime.utc_now(), 30, :day)
    {:ok, put} = Scope.update(card, :put_evidence, %{line: "expiry", until: until}, person)
    put
  end

  defp told(ctx, person) do
    MishkaCmsCore.Notify.Notification
    |> Ash.Query.filter(user_id == ^person.id and type == ^AnswerNotice.type())
    |> Ash.read!(authorize?: false, tenant: ctx.site.id)
  end

  defp ledger(ctx) do
    LevelChange
    |> Ash.Query.filter(workflow_id == ^ctx.workflow.id)
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  describe "evidence" do
    test "counts the runs at this level, the clean ones in a row and the failed ones of the week",
         ctx do
      ran!(ctx.workflow, "ggrgggsgg")

      numbers = Trust.numbers(loaded(ctx.workflow, ctx).evidence)

      assert numbers.runs == 8
      assert numbers.clean == 5
      assert numbers.failed_week == 1
      assert numbers.days == 1
      refute Map.has_key?(loaded(ctx.workflow, ctx).evidence, "failed_steps_week")
    end

    test "the failed runs it counts are those of the site's window of days", ctx do
      ran!(ctx.workflow, "ggrggg")
      repo = AshPostgres.DataLayer.Info.repo(Workflow, :mutate)

      repo.query!(
        "UPDATE mishka_automation_runs SET inserted_at = inserted_at - interval '10 days' WHERE workflow_id = $1 AND state = 'failed'",
        [Ecto.UUID.dump!(ctx.workflow.id)]
      )

      assert Trust.numbers(loaded(ctx.workflow, ctx).evidence).failed_week == 0

      # The row a save writes reaches the settings cache only through a broadcast, later.
      Receipts.setting!(
        ctx.site.id,
        MishkaAutomation.Settings.StandIns.plugin_key(Trust.plugin()),
        %{"value" => %{"runs" => 5, "clean" => 3, "spread_days" => 1, "window_days" => 14}}
      )

      assert Trust.rule(ctx.site.id).days == 14
      assert Trust.numbers(loaded(ctx.workflow, ctx).evidence).failed_week == 1
      assert {:error, :failed} = Trust.may_ask(loaded(fresh(ctx), ctx))
    end

    test "a cancelled run counts for neither side and never breaks the row", ctx do
      ran!(ctx.workflow, "grgxgxg")

      numbers = Trust.numbers(loaded(ctx.workflow, ctx).evidence)

      assert numbers.runs == 5
      assert numbers.clean == 3
      assert numbers.bad_state == "failed"
    end

    test "a run that finished with a warning counts as a run, and breaks the row", ctx do
      ran!(ctx.workflow, "gggwgg")

      numbers = Trust.numbers(loaded(ctx.workflow, ctx).evidence)

      assert numbers.runs == 6
      assert numbers.clean == 2
      assert numbers.failed_week == 0
      assert numbers.bad_number == 4
      assert numbers.bad_state == "warned"

      ran!(ctx.workflow, "w")
      assert Trust.numbers(loaded(ctx.workflow, ctx).evidence).clean == 0
    end

    test "the row counts from the newest of a failed run and a warned one", ctx do
      ran!(ctx.workflow, "gwggrg")

      numbers = Trust.numbers(loaded(ctx.workflow, ctx).evidence)
      assert %{clean: 1, bad_number: 5, bad_state: "failed"} = numbers

      ran!(ctx.workflow, "sx")
      assert Trust.numbers(loaded(ctx.workflow, ctx).evidence).clean == 1
    end

    test "starts again after a level change", ctx do
      ran!(ctx.workflow, "gggg")

      {:ok, _lowered} =
        Scope.update(fresh(ctx), :lower_level, %{level: 1, reason: "Asks first"}, ctx.admin)

      ran!(ctx.workflow, "gx")
      numbers = Trust.numbers(loaded(fresh(ctx), ctx).evidence)

      assert numbers.runs == 1
      assert numbers.clean == 1
    end

    test "a refused request changes no level, so the runs before it still count", ctx do
      earned(ctx)
      since = Ash.load!(fresh(ctx), :level_since, authorize?: false).level_since
      card = ask!(ctx)
      answer = %{"answer" => "rejected", "note" => "Not yet", "reason_kind" => "other"}
      {:ok, _refused} = Scope.update(card, :answer, %{answer: answer}, ctx.admin)

      workflow = Ash.load!(fresh(ctx), [:level_since, :evidence], authorize?: false)
      assert workflow.level_since == since
      assert Trust.numbers(workflow.evidence).runs == Trust.rule(nil).runs
    end

    test "reads the evidence of a page of workflows in one query", ctx do
      earned(ctx)

      {_workflows, tables} =
        queries(fn ->
          Workflow
          |> Ash.Query.load(:evidence)
          |> Ash.read!(actor: ctx.admin, tenant: ctx.site.id)
        end)

      assert Enum.count(tables, &(&1 == "mishka_automation_workflows")) == 1
    end
  end

  describe "asking to go up" do
    test "is refused until the rule holds", ctx do
      ran!(ctx.workflow, String.duplicate("g", Trust.rule(nil).runs - 1))

      assert {:error, error} =
               Scope.update(
                 fresh(ctx),
                 :ask_level,
                 %{to_id: ctx.admin.id, reason: "Please"},
                 ctx.publisher
               )

      assert unmarked(Exception.message(error)) =~ "#{Trust.rule(nil).runs} runs at this level"
      assert Exception.message(error) =~ "A run that finished with a warning breaks the row."
      refute request(ctx)
    end

    test "opens a level card for the person asked, once", ctx do
      earned(ctx)
      card = ask!(ctx)

      assert card.purpose == :level and card.state == :open and is_nil(card.run_id)
      assert card.card_class == "level"
      assert card.asked == ["user:" <> ctx.admin.id]
      assert card.decision["from"] == 2 and card.decision["to"] == 3

      {:ok, waiting} = MishkaAutomation.deck_waiting(actor: ctx.admin, tenant: ctx.site.id)
      assert Enum.any?(waiting, &(&1.id == card.id))

      assert {:error, error} =
               Scope.update(
                 fresh(ctx),
                 :ask_level,
                 %{to_id: ctx.admin.id, reason: "Again"},
                 ctx.publisher
               )

      assert Exception.message(error) =~ "asked already"
    end

    test "asks only a person who may raise, and only a publisher asks", ctx do
      earned(ctx)

      assert {:error, error} =
               Scope.update(
                 fresh(ctx),
                 :ask_level,
                 %{to_id: ctx.viewer.id, reason: "Please"},
                 ctx.publisher
               )

      assert unmarked(Exception.message(error)) =~ "may raise it to level 3"

      assert {:error, %Ash.Error.Forbidden{}} =
               Scope.update(
                 fresh(ctx),
                 :ask_level,
                 %{to_id: ctx.admin.id, reason: "Please"},
                 ctx.viewer
               )
    end

    test "a master asks on any site, with no tenant", ctx do
      earned(ctx)

      assert {:ok, _workflow} =
               Scope.update(
                 fresh(ctx),
                 :ask_level,
                 %{to_id: ctx.admin.id, reason: "Please"},
                 ctx.master
               )

      assert %{site_id: site_id} = request(ctx)
      assert site_id == ctx.site.id
    end

    test "another site's owner cannot ask or raise here", ctx do
      earned(ctx)
      other = create_site!()

      stranger =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      assert {:error, _refused} =
               Scope.update(
                 fresh(ctx),
                 :ask_level,
                 %{to_id: ctx.admin.id, reason: "Please"},
                 stranger
               )

      assert {:error, _refused} =
               Scope.update(
                 fresh(ctx),
                 :raise_level,
                 %{level: 3, until: DateTime.add(DateTime.utc_now(), 5, :day)},
                 stranger
               )

      assert fresh(ctx).level == 2
    end
  end

  describe "the gate and its answer" do
    test "a promotion without evidence is refused and names what is missing", ctx do
      earned(ctx)
      card = ask!(ctx)

      assert {:error, error} =
               Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, ctx.admin)

      assert Exception.message(error) =~ "It cannot go up yet. Still missing:"
      assert Exception.message(error) =~ "A tested undo"
      assert fresh(ctx).level == 2
      assert request(ctx).state == :open
    end

    test "with every line on record, approving raises it and the ledger keeps the evidence",
         ctx do
      earned(ctx)
      card = ctx |> ask!() |> record_all!(ctx.publisher)

      evidence = loaded(fresh(ctx), ctx).evidence
      assert Trust.missing(evidence, card.decision["evidence"], Trust.rule(ctx.site.id)) == []

      assert {:ok, answered} =
               Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, ctx.admin)

      assert answered.state == :answered and answered.answer_kind == :approved

      raised = fresh(ctx)
      assert raised.level == 3
      assert %DateTime{} = raised.level_until

      assert [%{kind: :raised, from: 2, level: 3} = entry | _rest] = ledger(ctx)
      assert entry.by_id == ctx.admin.id
      assert entry.evidence["clean"] == Trust.rule(nil).runs
      assert entry.evidence["on_record"] == 8
      assert entry.until

      assert [notice] = told(ctx, ctx.publisher)
      assert notice.title == "Your request to go up was approved"
      assert notice.severity == :success
      assert notice.body == ~s("Nightly check" now runs at level 3.)
      assert notice.link == MishkaAutomationWeb.Routes.workflow_path(ctx.workflow.id, "trust")
      assert told(ctx, ctx.admin) == []
    end

    test "a publisher puts lines on record but may not approve the raise", ctx do
      earned(ctx)
      card = ctx |> ask!() |> record_all!(ctx.publisher)

      assert {:error, _not_theirs} =
               Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, ctx.publisher)

      {:ok, waiting} =
        MishkaAutomation.deck_waiting(actor: ctx.publisher, tenant: ctx.site.id)

      refute Enum.any?(waiting, &(&1.id == card.id))
      assert fresh(ctx).level == 2
    end

    test "a measured line cannot be put on record by hand, nor an expiry past three months",
         ctx do
      earned(ctx)
      card = ask!(ctx)

      assert {:error, error} =
               Scope.update(card, :put_evidence, %{line: "runs", text: "Trust me"}, ctx.admin)

      assert Exception.message(error) =~ "measured"

      far = DateTime.add(DateTime.utc_now(), 120, :day)

      assert {:error, error} =
               Scope.update(card, :put_evidence, %{line: "expiry", until: far}, ctx.admin)

      assert Exception.message(error) =~ "Three months"

      until = DateTime.add(DateTime.utc_now(), 30, :day)
      {:ok, put} = Scope.update(card, :put_evidence, %{line: "expiry", until: until}, ctx.admin)
      said = put.decision["evidence"]["expiry"]["text"]
      assert unmarked(said) =~ ~r/^The raise ends on .+ Then it goes back to level 2\.$/

      {:ok, put} =
        Scope.update(card, :put_evidence, %{line: "scope", text: "Own records"}, ctx.admin)

      {:ok, off} = Scope.update(put, :put_evidence, %{line: "scope", off: true}, ctx.admin)
      refute Map.has_key?(off.decision["evidence"], "scope")
    end

    test "a line is seen by a person of the site or a master, never one of another site", ctx do
      earned(ctx)
      card = ask!(ctx)
      elsewhere = create_user_with_permissions!(@reader, site_id: create_site!().id)
      line = %{line: "scope", text: "Own records"}

      for actor <- [ctx.admin, ctx.master] do
        assert {:error, error} =
                 Scope.update(card, :put_evidence, Map.put(line, :by_id, elsewhere.id), actor)

        assert Exception.message(error) =~ "people of this site"
      end

      for by <- [ctx.publisher, ctx.master] do
        assert {:ok, put} =
                 Scope.update(card, :put_evidence, Map.put(line, :by_id, by.id), ctx.admin)

        assert put.decision["evidence"]["scope"]["by_id"] == by.id
      end
    end

    test "refusing keeps the reason in the ledger, tells the asker why, and the level stays",
         ctx do
      ref = watch_telemetry([AnswerNotice.told_event()])
      earned(ctx)
      card = ask!(ctx)
      answer = %{"answer" => "rejected", "note" => "No tested undo", "reason_kind" => "other"}

      assert {:ok, _refused} = Scope.update(card, :answer, %{answer: answer}, ctx.admin)

      assert fresh(ctx).level == 2

      assert [%{kind: :refused, from: 2, level: 3, reason: "No tested undo"} | _rest] =
               ledger(ctx)

      assert [notice] = told(ctx, ctx.publisher)
      assert notice.type == "automation:level:answered"
      assert notice.title == "Your request to go up was refused"
      assert notice.severity == :error
      assert notice.body == ~s("Nightly check" stays at level 2. Why: No tested undo)

      card_id = card.id
      assert_received {_event, ^ref, %{count: 1}, %{wait_id: ^card_id, kind: :rejected}}
    end
  end

  describe "who raises" do
    test "a master acting in a picked site raises there; a publisher does not", ctx do
      master = create_user_with_permissions!(["admin:dashboard:automation:workflow"])
      acting = MishkaCmsCore.Accounts.AdminSite.acting(master, ctx.site.id)

      assert Trust.raiser?(acting)
      assert Trust.raiser?(master)
      refute Trust.raiser?(ctx.publisher)
      assert :ok = Trust.may_raise(acting, ctx.workflow, 4)
    end

    test "a master acting in a picked site with a narrow permission raises, raises anyway, undoes and lowers",
         ctx do
      master = create_user_with_permissions!(["admin:dashboard:automation:workflow"])
      acting = MishkaCmsCore.Accounts.AdminSite.acting(master, ctx.site.id)
      until = DateTime.add(DateTime.utc_now(), 10, :day)
      earned(ctx)

      assert {:ok, _asked} =
               Scope.update(
                 fresh(ctx),
                 :ask_level,
                 %{to_id: ctx.admin.id, reason: "Weeks without a wrong action."},
                 acting
               )

      assert {:ok, %{level: 3}} =
               Scope.update(
                 fresh(ctx),
                 :raise_level,
                 %{level: 3, until: until, anyway: "Migration weekend"},
                 acting
               )

      assert {:ok, %{level: 2}} = Scope.update(fresh(ctx), :undo_raise, %{level: 2}, acting)

      assert {:ok, %{level: 1}} =
               Scope.update(fresh(ctx), :lower_level, %{level: 1, reason: "Asks first"}, acting)

      assert [%{kind: :dropped, by_id: by_id} | _rest] = ledger(ctx)
      assert by_id == master.id
    end
  end

  describe "the checks each level asks for" do
    test "by default a move to level 3 needs what it touches, what can go wrong and an undo",
         ctx do
      rule = Trust.rule(ctx.site.id)

      assert Trust.required_lines(rule, 2) == ~w(scope cases runs remain)
      assert Trust.required_lines(rule, 3) == ~w(scope failures cases runs undo remain)
      assert Trust.required_lines(rule, 4) == Trust.lines()

      custom = %{rule | checks: Map.put(rule.checks, 3, ["silent"])}
      assert Trust.required_lines(custom, 3) == ~w(cases runs silent remain)
    end

    test "approving needs only the lines of its level, and a raise with no end date lasts three months",
         ctx do
      earned(ctx)
      card = ask!(ctx)

      card =
        Enum.reduce(~w(scope failures undo), card, fn line, card ->
          {:ok, put} =
            Scope.update(card, :put_evidence, %{line: line, text: "Seen on run #12."}, ctx.admin)

          put
        end)

      rule = Trust.rule(ctx.site.id)
      evidence = loaded(fresh(ctx), ctx).evidence
      assert Trust.missing(evidence, card.decision["evidence"], rule, 3) == []
      assert "expiry" in Trust.missing(evidence, card.decision["evidence"], rule)

      assert {:ok, _answered} =
               Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, ctx.admin)

      raised = fresh(ctx)
      assert raised.level == 3
      three_months = DateTime.shift(DateTime.utc_now(), month: 3)
      assert abs(DateTime.diff(raised.level_until, three_months, :second)) < 60
    end

    test "an expiry date that has passed is not on record", ctx do
      rule = Trust.rule(ctx.site.id)
      past = DateTime.utc_now() |> DateTime.add(-1, :day) |> DateTime.to_iso8601()
      ahead = DateTime.utc_now() |> DateTime.add(5, :day) |> DateTime.to_iso8601()

      refute Trust.on_record(nil, %{"expiry" => %{"until" => past, "text" => "Ends"}}, rule)[
               "expiry"
             ]

      assert Trust.on_record(nil, %{"expiry" => %{"until" => ahead, "text" => "Ends"}}, rule)[
               "expiry"
             ]

      assert "expiry" in Trust.missing(nil, %{"expiry" => %{"until" => past}}, rule, 4)

      now = DateTime.utc_now()

      assert DateTime.diff(Trust.raise_until(%{"expiry" => %{"until" => past}}, now), now, :day) >
               80
    end

    test "the runs must spread over the site's days before it may ask", ctx do
      {:ok, _saved} =
        MishkaAutomation.Settings.StandIns.save_plugin_settings(
          ctx.admin,
          ctx.site.id,
          "mishka_automation_trust",
          %{
            "runs" => "5",
            "clean" => "3",
            "drop" => "3",
            "drop_checks" => "3",
            "spread_days" => "2",
            "window_days" => "7",
            "request_days" => "30"
          }
        )

      ran!(ctx.workflow, "ggggg")
      assert Trust.may_ask(loaded(fresh(ctx), ctx)) == {:error, :spread}

      assert {:error, error} =
               Scope.update(
                 fresh(ctx),
                 :ask_level,
                 %{to_id: ctx.admin.id, reason: "Please"},
                 ctx.publisher
               )

      assert unmarked(Exception.message(error)) =~ "over at least 2 days"
    end
  end

  describe "a raise that ends" do
    test "drops a level by itself, its why naming the day in the site's time zone", ctx do
      site_zone!(ctx, "America/Los_Angeles")

      until = ~U[2026-12-12 03:00:00Z]

      Ecto.Adapters.SQL.query!(
        AshPostgres.DataLayer.Info.repo(Workflow, :mutate),
        "UPDATE mishka_automation_workflows SET level = 3, level_until = $2 WHERE id = $1",
        [Ecto.UUID.dump!(ctx.workflow.id), until]
      )

      fresh(ctx)
      |> Ash.Changeset.for_update(:drop_level, %{},
        tenant: ctx.site.id,
        authorize?: false
      )
      |> Ash.update!()

      dropped = fresh(ctx)
      assert dropped.level == 2
      assert unmarked(dropped.level_reason) == "By itself: the raise ended on Dec 11."

      # The Control room's log says so too, outside every run (#79).
      assert %{run_id: nil, about_workflow_id: about, message: message} =
               RunEvent
               |> Ash.Query.filter(kind == "level_dropped")
               |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)

      assert about == ctx.workflow.id
      assert unmarked(message) =~ ~r/went from level 3 to level 2. By itself: the raise ended on/
    end
  end

  describe "a raise over another raise" do
    # The workflow of the setup lowered to level 1, then raised to 2 until `days` from now.
    defp limited!(ctx, days) do
      lower!(ctx, 1)
      raise!(ctx, 2, days)
    end

    defp raise!(ctx, level, days) do
      until = DateTime.add(DateTime.utc_now(), days, :day)
      params = %{level: level, until: until, anyway: "A trial"}
      {:ok, %{level: ^level}} = Scope.update(fresh(ctx), :raise_level, params, ctx.admin)
      until
    end

    defp lower!(ctx, level) do
      params = %{level: level, reason: "Too early"}
      {:ok, %{level: ^level}} = Scope.update(fresh(ctx), :lower_level, params, ctx.admin)
    end

    defp tick, do: AshOban.Test.schedule_and_run_triggers({Workflow, :level_ended})
    defp stands(ctx), do: ctx |> fresh() |> Map.take([:level, :level_until])

    defp ended!(ctx),
      do: Ash.Seed.update!(fresh(ctx), %{level_until: DateTime.add(DateTime.utc_now(), -60)})

    test "one that ends after the one under it drops twice, each on its own day", ctx do
      limited!(ctx, 5)
      raise!(ctx, 3, 10)
      now = DateTime.utc_now()
      [second, first] = [DateTime.add(now, -3, :day), DateTime.add(now, -9, :day)]

      # Both days have passed.
      [entry | _older] = ledger(ctx)
      evidence = Map.put(entry.evidence, "until_before", DateTime.to_iso8601(first))
      Ash.Seed.update!(entry, %{evidence: evidence})
      Ash.Seed.update!(fresh(ctx), %{level_until: second})

      tick()
      assert stands(ctx) == %{level: 2, level_until: first}
      tick()
      assert stands(ctx) == %{level: 1, level_until: nil}

      zone = MishkaAutomation.SiteClock.zone(ctx.site.id)
      day = &unmarked(MishkaCmsCore.Localized.date(&1, :MMMd, time_zone: zone))

      assert [%{kind: :dropped, from: 2} = last, %{kind: :dropped, from: 3} = one | _] =
               ledger(ctx)

      assert unmarked(one.reason) == "By itself: the raise ended on #{day.(second)}."
      assert unmarked(last.reason) == "By itself: the raise ended on #{day.(first)}."
    end

    test "one that ends before the one under it leaves that level its own end", ctx do
      until = limited!(ctx, 10)
      raise!(ctx, 3, 5)
      ended!(ctx)

      tick()
      assert stands(ctx) == %{level: 2, level_until: until}
      tick()
      assert stands(ctx) == %{level: 2, level_until: until}
    end

    test "after a lowering, the end is that of the raise that runs now, not of an older one",
         ctx do
      limited!(ctx, 10)
      raise!(ctx, 3, 20)
      until = limited!(ctx, 15)
      raise!(ctx, 3, 5)
      ended!(ctx)

      tick()
      assert stands(ctx) == %{level: 2, level_until: until}

      # A level it was made at has no end.
      other = Map.merge(ctx, live_workflow())
      raise!(other, 3, 5)
      lower!(other, 2)
      assert stands(other) == %{level: 2, level_until: nil}
    end

    test "failed runs, checks and a person lower it to a level that keeps its end", ctx do
      until = limited!(ctx, 10)
      held = %{"held_runs" => [%{"number" => 1}]}

      for {action, params} <- [
            drop_for_failures: %{failed: 3},
            drop_for_checks: %{checks: ["Links"], evidence: held}
          ] do
        raise!(ctx, 3, 5)
        opts = [tenant: ctx.site.id, authorize?: false]
        fresh(ctx) |> Ash.Changeset.for_update(action, params, opts) |> Ash.update!()
        assert stands(ctx) == %{level: 2, level_until: until}
      end

      raise!(ctx, 3, 20)
      raise!(ctx, 4, 5)
      lower!(ctx, 2)
      assert stands(ctx) == %{level: 2, level_until: until}

      # Lowered to the level it is at, it stays as it is.
      lower!(ctx, 2)
      assert stands(ctx) == %{level: 2, level_until: until}
    end

    test "taken back, it gives the end of the one under it, whatever its evidence said", ctx do
      until = limited!(ctx, 10)

      params = %{
        level: 3,
        until: DateTime.add(DateTime.utc_now(), 5, :day),
        anyway: "A trial",
        evidence: %{"until_before" => nil}
      }

      {:ok, raised} = Scope.update(fresh(ctx), :raise_level, params, ctx.admin)
      assert {:ok, _back} = RaiseBack.straight(raised.id, ctx.admin)
      assert stands(ctx) == %{level: 2, level_until: until}
    end
  end

  describe "raise anyway" do
    defp approve_anyway(card, person, anyway),
      do:
        Scope.update(
          card,
          :answer,
          %{answer: %{"answer" => "approved"}, anyway: anyway},
          person
        )

    test "the site's owner approves a request with lines missing by giving why, and the ledger keeps it",
         ctx do
      earned(ctx)
      card = ask!(ctx)

      assert {:error, error} = approve_anyway(card, ctx.admin, "  ")
      assert Exception.message(error) =~ "It cannot go up yet. Still missing:"

      assert {:ok, _answered} = approve_anyway(card, ctx.admin, "  The launch needs it today ")
      assert fresh(ctx).level == 3

      assert [%{kind: :raised, by_id: by_id} = entry | _rest] = ledger(ctx)
      assert by_id == ctx.admin.id
      assert entry.anyway == "The launch needs it today"
      assert entry.evidence["missing"] == ~w(scope failures undo)
    end

    test "a master raises a workflow straight from it with a reason, never without one", ctx do
      until = DateTime.add(DateTime.utc_now(), 10, :day)

      assert {:error, error} =
               Scope.update(fresh(ctx), :raise_level, %{level: 3, until: until}, ctx.master)

      assert Exception.message(error) =~ "Representative runs"

      assert {:ok, %{level: 3}} =
               Scope.update(
                 fresh(ctx),
                 :raise_level,
                 %{level: 3, until: until, anyway: "Migration weekend"},
                 ctx.master
               )

      assert [%{kind: :raised, anyway: "Migration weekend"} = entry | _rest] = ledger(ctx)
      assert entry.by_id == ctx.master.id
      assert "runs" in entry.evidence["missing"]
    end

    test "a workflow that is failing now is not raised, with a reason or on a request's answer",
         ctx do
      earned(ctx)
      card = ctx |> ask!() |> record_all!(ctx.publisher)
      ran!(ctx.workflow, "r")
      until = DateTime.add(DateTime.utc_now(), 10, :day)
      params = %{level: 3, until: until, anyway: "It must go out"}

      for {record, action, asked} <- [
            {fresh(ctx), :raise_level, params},
            {card, :answer, %{answer: %{"answer" => "approved"}, anyway: "It must go out"}}
          ] do
        assert {:error, error} = Scope.update(record, action, asked, ctx.admin)
        assert Exception.message(error) =~ "It is failing now. Fix it first."
      end

      assert {fresh(ctx).level, request(ctx).state} == {2, :open}

      ran!(ctx.workflow, "g")
      assert {:ok, %{level: 3}} = Scope.update(fresh(ctx), :raise_level, params, ctx.admin)
    end

    test "only a master or its own site's owner raises it anyway", ctx do
      until = DateTime.add(DateTime.utc_now(), 10, :day)
      params = %{level: 3, until: until, anyway: "It must go out"}
      other = live_workflow()

      for person <- [ctx.publisher, ctx.viewer, other.admin] do
        assert {:error, _refused} = Scope.update(fresh(ctx), :raise_level, params, person)
      end

      assert fresh(ctx).level == 2
    end

    test "taking a raise made anyway back needs the same person, in time, at the level it made",
         ctx do
      until = DateTime.add(DateTime.utc_now(), 10, :day)

      raise = fn ->
        {:ok, raised} =
          Scope.update(
            fresh(ctx),
            :raise_level,
            %{level: 3, until: until, anyway: "It must go out"},
            ctx.admin
          )

        raised
      end

      id = raise.().id
      late = DateTime.add(DateTime.utc_now(), Trust.undo_seconds() + 5, :second)

      assert {:error, "It is too late" <> _} = RaiseBack.straight(id, ctx.admin, late)
      assert {:error, "Its level changed" <> _} = RaiseBack.straight(id, ctx.master)
      assert {:error, _hidden} = RaiseBack.straight(id, live_workflow().admin)
      assert {:ok, %{level: 2}} = RaiseBack.straight(id, ctx.admin)
      assert {:error, "Its level changed" <> _} = RaiseBack.straight(id, ctx.admin)
      assert [%{kind: :undone}, %{kind: :raised} | _older] = ledger(ctx)
    end

    test "no publish moves the level: not the next one, nor an earlier version published again",
         ctx do
      until = DateTime.add(DateTime.utc_now(), 10, :day)
      params = %{level: 3, until: until, anyway: "It must go out"}
      %{live_version_id: at_two} = fresh(ctx)
      {:ok, _raised} = Scope.update(fresh(ctx), :raise_level, params, ctx.admin)

      stands = fn ->
        workflow = fresh(ctx)

        {workflow.level, workflow.draft["limits"]["level"], workflow.level_until == until,
         length(ledger(ctx))}
      end

      kept = stands.()
      assert {3, 3, true, _lines} = kept

      {:ok, published} = Scope.update(fresh(ctx), :publish, %{}, ctx.admin)
      assert stands.() == kept
      at_three = published.live_version_id
      refute at_three == at_two

      {:ok, _back} = Scope.update(fresh(ctx), :restore, %{version_id: at_two}, ctx.admin)
      assert stands.() == kept

      {:ok, _lowered} =
        Scope.update(fresh(ctx), :lower_level, %{level: 1, reason: "Too early"}, ctx.admin)

      lowered = stands.()
      assert {1, 1, false, _lines} = lowered

      {:ok, _back} = Scope.update(fresh(ctx), :restore, %{version_id: at_three}, ctx.admin)
      assert stands.() == lowered
    end

    test "a raise with its evidence full keeps no reason to go anyway", ctx do
      earned(ctx)
      card = ctx |> ask!() |> record_all!(ctx.publisher)

      assert {:ok, _answered} = approve_anyway(card, ctx.admin, "Just in case")
      assert [%{kind: :raised, anyway: nil} = entry | _rest] = ledger(ctx)
      refute Map.has_key?(entry.evidence, "missing")
    end
  end

  describe "this month" do
    test "begins at midnight of the first day of the site's calendar month, in its time zone",
         ctx do
      now = ~U[2026-12-31 20:00:00Z]

      # The site's zone is its triggers' (`Run.List.zone/1`, tested in run_list_test.exs): UTC here.
      assert Trust.month_start(ctx.site.id, now) == ~U[2026-12-01 00:00:00.000000Z]

      since = &MishkaAutomation.Run.List.since("this_month", &1, &2)
      assert since.(now, "Asia/Kolkata") == ~U[2026-12-31 18:30:00.000000Z]
      assert since.(~U[2026-12-02 20:00:00Z], "Asia/Kolkata") == ~U[2026-11-30 18:30:00.000000Z]
      assert since.(now, "America/New_York") == ~U[2026-12-01 05:00:00.000000Z]
    end
  end

  describe "a request that no longer fits" do
    defp closed(ctx) do
      Enum.filter(ledger(ctx), &(&1.kind in [:closed, :expired]))
    end

    test "closes in the same transaction when the level is raised another way, and a new ask may open",
         ctx do
      ref = watch_telemetry([MishkaAutomation.Resources.Changes.LevelRequestEnded.ended_event()])
      earned(ctx)
      card = ask!(ctx)
      until = DateTime.add(DateTime.utc_now(), 10, :day)

      {:ok, _raised} =
        Scope.update(
          fresh(ctx),
          :raise_level,
          %{level: 3, until: until, anyway: "Urgent fix week"},
          ctx.admin
        )

      assert request(ctx).state == :cancelled
      card_id = card.id
      assert_received {_event, ^ref, %{count: 1}, %{wait_id: ^card_id, how: :closed}}

      assert [%{kind: :closed, from: 2, level: 3} = entry] = closed(ctx)
      assert unmarked(entry.reason) == "Closed: the workflow moved to level 3."
      assert unmarked(entry.workflow_name) == "Nightly check"
      assert entry.by_id == ctx.admin.id
      assert entry.evidence["request_id"] == card.id

      assert is_nil(loaded(fresh(ctx), ctx).open_request_id)
    end

    test "closes when the level is lowered, or the workflow is paused or archived", ctx do
      earned(ctx)
      ask!(ctx)

      {:ok, _lowered} =
        Scope.update(fresh(ctx), :lower_level, %{level: 1, reason: "Quiet"}, ctx.admin)

      assert [%{reason: "Closed: the workflow moved to level 1."}] = closed(ctx)

      {:ok, _raised} =
        Scope.update(
          fresh(ctx),
          :raise_level,
          %{level: 2, until: DateTime.add(DateTime.utc_now(), 10, :day), anyway: "Back again"},
          ctx.admin
        )

      earned(ctx)
      ask!(ctx)
      {:ok, _paused} = Scope.update(fresh(ctx), :pause, %{reason: "Busy week"}, ctx.admin)

      assert [%{reason: "Closed: the workflow was paused."} | _older] = closed(ctx)
      assert request(ctx).state == :cancelled

      {:ok, _archived} = Scope.archive(fresh(ctx), %{reason: "Done"}, ctx.admin)
      assert length(closed(ctx)) == 2
    end

    test "a raise taken back keeps the request it opened again open", ctx do
      earned(ctx)
      card = ctx |> ask!() |> record_all!(ctx.publisher)

      {:ok, done} = Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, ctx.admin)
      {:ok, open} = Scope.update(done, :undo_level_answer, %{}, ctx.admin)

      assert open.state == :open
      assert request(ctx).state == :open
      assert fresh(ctx).level == 2
      assert closed(ctx) == []
    end

    test "an answer taken back in two pages is taken back once, and the second page is told",
         ctx do
      earned(ctx)
      card = ctx |> ask!() |> record_all!(ctx.publisher)

      {:ok, done} =
        Scope.update(
          card,
          :answer,
          %{answer: %{"answer" => "rejected", "note" => "Not yet"}},
          ctx.admin
        )

      {:ok, _open} = Scope.update(done, :undo_level_answer, %{}, ctx.admin)

      assert {:error, error} = Scope.update(done, :undo_level_answer, %{}, ctx.admin)
      assert Exception.message(error) =~ "taken back already"
      assert request(ctx).state == :open
      assert Enum.count(ledger(ctx), &(&1.kind == :undone)) == 1
    end

    test "a request answered as its workflow is paused keeps its answer", ctx do
      earned(ctx)
      card = ctx |> ask!() |> record_all!(ctx.publisher)

      {:ok, _done} =
        Scope.update(
          card,
          :answer,
          %{answer: %{"answer" => "rejected", "note" => "Not yet"}},
          ctx.admin
        )

      assert {:error, %{errors: [%Ash.Error.Changes.StaleRecord{}]}} =
               card
               |> Ash.Changeset.for_update(
                 :close_level_request,
                 %{workflow_level: 2, workflow_state: :paused},
                 tenant: ctx.site.id,
                 authorize?: false
               )
               |> Ash.update()

      assert request(ctx).state == :answered
    end

    test "ends when nobody answers it in the site's days, and the history says so", ctx do
      ref = watch_telemetry([MishkaAutomation.Resources.Changes.LevelRequestEnded.ended_event()])
      earned(ctx)
      card = ask!(ctx)
      days = Trust.rule(ctx.site.id).request_days

      assert abs(DateTime.diff(card.until, DateTime.add(DateTime.utc_now(), days, :day))) < 60

      repo = AshPostgres.DataLayer.Info.repo(Wait, :mutate)

      repo.query!(
        "UPDATE mishka_automation_waits SET until = (now() AT TIME ZONE 'utc') - interval '1 minute' WHERE id = $1",
        [Ecto.UUID.dump!(card.id)]
      )

      AshOban.Test.schedule_and_run_triggers({Wait, :expire}, with_recursion: true)

      assert request(ctx).state == :expired
      assert [%{kind: :expired, from: 2, level: 3, by_id: nil} = entry] = closed(ctx)
      assert entry.reason =~ "Expired: nobody answered it in"
      card_id = card.id
      assert_received {_event, ^ref, %{count: 1}, %{wait_id: ^card_id, how: :expired}}
      assert entry.workflow_name == "Nightly check"
      assert fresh(ctx).level == 2

      assert ask!(ctx).state == :open
    end
  end

  describe "raising, lowering and dropping" do
    test "raising needs the site's owner or a master, one step, until a day ahead", ctx do
      earned(ctx)
      until = DateTime.add(DateTime.utc_now(), 10, :day)

      assert {:error, %Ash.Error.Forbidden{}} =
               Scope.update(fresh(ctx), :raise_level, %{level: 3, until: until}, ctx.publisher)

      assert {:error, error} =
               Scope.update(fresh(ctx), :raise_level, %{level: 4, until: until}, ctx.admin)

      assert Exception.message(error) =~ "one step at a time"

      assert {:ok, %{level: 3}} =
               Scope.update(
                 fresh(ctx),
                 :raise_level,
                 %{level: 3, until: until, anyway: "Owner asked"},
                 ctx.master
               )
    end

    test "a raise that ended drops one level by itself", ctx do
      until = DateTime.add(DateTime.utc_now(), 1, :day)

      {:ok, _raised} =
        Scope.update(
          fresh(ctx),
          :raise_level,
          %{level: 3, until: until, anyway: "A short trial"},
          ctx.admin
        )

      repo = AshPostgres.DataLayer.Info.repo(Workflow, :mutate)

      repo.query!(
        "UPDATE mishka_automation_workflows SET level_until = (now() AT TIME ZONE 'UTC') - interval '1 minute' WHERE id = $1",
        [Ecto.UUID.dump!(ctx.workflow.id)]
      )

      AshOban.Test.schedule_and_run_triggers({Workflow, :level_ended}, with_recursion: true)

      dropped = fresh(ctx)
      assert dropped.level == 2 and is_nil(dropped.level_until)
      assert [%{kind: :dropped, from: 3, level: 2, by_id: nil} = entry | _rest] = ledger(ctx)
      assert entry.reason =~ "By itself"
    end

    test "a saved draft never moves the level", ctx do
      workflow = fresh(ctx)
      draft = put_in(workflow.draft, [Access.key("limits", %{}), "level"], 4)

      {:ok, saved} = Scope.update(workflow, :save_draft, %{draft: draft}, ctx.admin)

      assert saved.level == 2
      assert saved.draft["limits"]["level"] == 2
    end
  end

  describe "the ledger" do
    test "keeps a deleted workflow's history with its name, and a site's deletion still takes it",
         ctx do
      {:ok, _lowered} =
        Scope.update(fresh(ctx), :lower_level, %{level: 1, reason: "Quiet"}, ctx.admin)

      assert [%{kind: :dropped, workflow_name: "Nightly check"}, %{kind: :created} = made] =
               ledger(ctx)

      assert made.workflow_name == "Nightly check"

      :ok = Ash.destroy!(fresh(ctx), action: :destroy, actor: ctx.admin, tenant: ctx.site.id)

      kept =
        LevelChange
        |> Ash.Query.filter(workflow_name == "Nightly check")
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)

      assert [_, _] = kept
      assert Enum.all?(kept, &is_nil(&1.workflow_id))

      assert [%{kind: :dropped, workflow_id: nil}] =
               MishkaAutomation.level_ledger!(%{q: "nightly"},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )

      references =
        Map.new(AshPostgres.DataLayer.Info.references(LevelChange), &{&1.relationship, &1})

      assert references[:site].on_delete == :delete
      assert references[:workflow].on_delete == :nilify
    end

    test "keeps each kind, finds by words, and a site reads only its own", ctx do
      earned(ctx)
      card = ask!(ctx)
      answer = %{"answer" => "rejected", "note" => "Not yet", "reason_kind" => "other"}
      {:ok, _refused} = Scope.update(card, :answer, %{answer: answer}, ctx.admin)

      {:ok, _lowered} =
        Scope.update(fresh(ctx), :lower_level, %{level: 1, reason: "Quiet"}, ctx.admin)

      read = fn args, opts -> MishkaAutomation.level_ledger!(args, opts) end
      opts = [actor: ctx.admin, tenant: ctx.site.id]

      assert [%{kind: :refused}] = read.(%{kind: :refused}, opts)
      assert [%{kind: :dropped}] = read.(%{kind: :dropped}, opts)
      assert [%{reason: "Not yet"}] = read.(%{q: "not yet"}, opts)

      other = create_site!()

      stranger =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      assert [] = read.(%{}, actor: stranger, tenant: other.id)

      all =
        LevelChange
        |> Ash.Query.for_read(:master_ledger, %{}, actor: ctx.master)
        |> Ash.read!(actor: ctx.master)

      assert Enum.any?(all, &(&1.workflow_id == ctx.workflow.id))
    end
  end
end
