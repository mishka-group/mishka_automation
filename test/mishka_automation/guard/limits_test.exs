# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Guard.LimitsTest do
  @moduledoc """
  How much words from outside may start in a day (#392): a writer's number, a door's, its money, the same text, a long text, a new
  account, a known writer and a plugin's check, each on a real trigger; what is held waits as a run for a person or the next day and
  nothing of it runs.
  """
  # The compiled events, the counts and the job queue are every test's.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.Events
  alias MishkaAutomation.Guard.{Counts, Held, Known, Limits}
  alias MishkaAutomation.{GuardWriter, Run, Scope, Signal, StepRun, Trigger, Wait}
  alias MishkaAutomation.Resources.Actions.{Fire, ReleaseHeld}

  doctest Limits

  @engine %{private: %{ash_oban?: true}}

  defmodule Spam do
    @moduledoc "Holds what says so, and raises on `boom`."
    use MishkaInstaller.Event.Hook, event: "automation:guard:check"

    @impl true
    def call(%{input: %{"text" => "buy " <> _rest}} = data),
      do: {:reply, %{data | decision: {:hold, "It looks like spam."}}}

    def call(%{input: %{"text" => "boom " <> _rest}}), do: raise("no")

    def call(%{input: %{"text" => "odd " <> _rest}} = data),
      do: {:reply, %{data | decision: {:reply_myself, "hi"}}}

    def call(data), do: {:reply, data}
  end

  setup do
    ctx = live_workflow()

    webhook =
      MishkaAutomation.add_trigger!(
        %{workflow_id: ctx.workflow.id, type: "webhook", settings: %{"verify" => "hmac_sha256"}},
        opts(ctx)
      )

    Map.put(ctx, :trigger, webhook)
  end

  defp limits!(ctx, limits) do
    {:ok, trigger} = Scope.update(ctx.trigger, :set_limits, %{limits: limits}, ctx.admin)
    %{ctx | trigger: trigger}
  end

  defp send!(ctx, who, text, more \\ %{}) do
    {:ok, signal} =
      MishkaAutomation.fire_trigger(
        ctx.trigger,
        Map.merge(
          %{payload: %{"from" => who, "text" => text}, event_id: Ash.UUID.generate()},
          more
        ),
        tenant: ctx.site.id,
        context: @engine
      )

    signal
  end

  defp runs(ctx),
    do: Run |> Ash.Query.sort(id: :asc) |> Ash.read!(tenant: ctx.site.id, authorize?: false)

  defp held(ctx), do: Enum.filter(runs(ctx), &(&1.state == :held))

  defp cards(ctx),
    do:
      Wait
      |> Ash.Query.filter(purpose == :extension)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

  defp answer!(ctx, card, kind) do
    Scope.update(card, :answer, %{answer: %{"answer" => kind, "note" => "Looked at."}}, ctx.admin)
  end

  describe "a writer" do
    test "over their number starts nothing, keeps no row and opens no card; another writer goes on",
         ctx do
      ctx = limits!(ctx, %{"writer_in" => "from", "writer_day" => "2"})
      ref = watch_telemetry([Limits.limited_event()])

      assert send!(ctx, "nina", "one thing").outcome == :started
      assert send!(ctx, "Nina", "two things").outcome == :started
      over = send!(ctx, "nina", "three things")
      assert over.outcome == :skipped
      assert Fire.limited(over) in 1..86_400//1
      assert over.note =~ "Try again tomorrow"
      assert send!(ctx, "ben", "one thing").outcome == :started

      assert length(runs(ctx)) == 3
      assert cards(ctx) == []
      assert_received {[_, _, :limited], ^ref, %{count: 1}, %{why: :writer, held: false}}
    end

    test "known to the site has more room, and knowing them asks no query a message", ctx do
      ctx = limits!(ctx, %{"writer_in" => "from", "writer_day" => "1", "known_day" => "3"})

      {:ok, _known} =
        Scope.create(
          GuardWriter,
          :add,
          %{trigger_id: ctx.trigger.id, name: "Nina"},
          ctx.admin,
          ctx.site.id
        )

      for n <- 1..3, do: assert(send!(ctx, "nina", "thing #{n}").outcome == :started)
      assert send!(ctx, "nina", "thing 4").outcome == :skipped
      assert send!(ctx, "ben", "thing 1").outcome == :started
      assert send!(ctx, "ben", "thing 2").outcome == :skipped

      {_known?, asked} =
        queries(fn ->
          Known.known?(ctx.site.id, ctx.trigger.id, Limits.writer(ctx.site.id, "nina"))
        end)

      assert asked == []
    end

    test "is known by no name where the webhook checks nothing", ctx do
      open =
        MishkaAutomation.add_trigger!(
          %{workflow_id: ctx.workflow.id, type: "webhook", settings: %{"verify" => "address"}},
          opts(ctx)
        )

      assert {:error, %Ash.Error.Invalid{}} =
               Scope.create(
                 GuardWriter,
                 :add,
                 %{trigger_id: open.id, name: "Nina"},
                 ctx.admin,
                 ctx.site.id
               )

      # A row from before its check was taken away counts for nothing.
      {:ok, _known} =
        Scope.create(
          GuardWriter,
          :add,
          %{trigger_id: ctx.trigger.id, name: "Nina"},
          ctx.admin,
          ctx.site.id
        )

      hash = Limits.writer(ctx.site.id, "nina")
      assert Known.known?(ctx.site.id, ctx.trigger.id, hash)

      unchecked = %{
        ctx.trigger
        | settings: %{"verify" => "address"},
          limits: %{"writer_in" => "from", "writer_day" => 1, "known_day" => 9}
      }

      assert :ok = Limits.asked(unchecked, %{payload: %{"from" => "nina", "text" => "a b"}})

      assert {:limited, _, _} =
               Limits.asked(unchecked, %{payload: %{"from" => "nina", "text" => "c d"}})
    end

    test "who sends one text again and again is stopped, and it uses none of their number", ctx do
      ctx = limits!(ctx, %{"writer_in" => "from", "writer_day" => "3", "same_text" => "2"})
      for _ <- 1..2, do: assert(send!(ctx, "nina", "hello there").outcome == :started)
      for _ <- 1..3, do: assert(send!(ctx, "nina", "hello there").note =~ "same text")
      assert send!(ctx, "nina", "something else").outcome == :started
      assert send!(ctx, "nina", "a fourth one").note =~ "as many messages"
    end
  end

  test "a text that is too long starts nothing", ctx do
    ctx = limits!(ctx, %{"letters" => "10"})
    assert send!(ctx, "nina", "short one").outcome == :started
    assert send!(ctx, "nina", "this is a long one").note =~ "too long"
  end

  describe "the door" do
    test "over its number holds the start: nothing runs, one card a day opens, and a yes lets all begin",
         ctx do
      ctx = limits!(ctx, %{"door_day" => "1"})
      assert send!(ctx, "a", "one thing").outcome == :started
      assert %{outcome: :queued, note: note} = send!(ctx, "b", "two things")
      assert note =~ "came through this door today"
      send!(ctx, "c", "three things")
      over = send!(ctx, "d", "four things")
      assert Fire.limited(over), "a door holds as many as one more day's number"

      drain()
      assert [%{held_for: :guard, held_until: %DateTime{}, trigger_id: id}] = held(ctx)
      assert id == ctx.trigger.id

      ids = Enum.map(held(ctx), & &1.id)
      steps = Ash.Query.filter(StepRun, run_id in ^ids)
      assert Ash.count!(steps, tenant: ctx.site.id, authorize?: false) == 0

      assert [card] = cards(ctx)
      assert {:ok, _answered} = answer!(ctx, card, "approved")
      assert held(ctx) == []
    end

    test "a no ends what waits, and it never ran", ctx do
      ctx = limits!(ctx, %{"door_day" => "1"})
      send!(ctx, "a", "one thing")
      send!(ctx, "b", "two things")
      assert [card] = cards(ctx)
      {:ok, _answered} = answer!(ctx, card, "rejected")

      assert [%{state: :cancelled, error: "A person left it alone.", started_at: nil}] =
               Enum.filter(runs(ctx), &(&1.state == :cancelled))
    end

    test "what waited begins with the next day and counts in it", ctx do
      ctx = limits!(ctx, %{"door_day" => "1"})
      send!(ctx, "a", "one thing")
      send!(ctx, "b", "two things")
      [run] = held(ctx)

      :ok = ReleaseHeld.release(ctx.site.id)
      assert [_still] = held(ctx)

      Ash.Seed.update!(run, %{held_until: DateTime.add(DateTime.utc_now(), -1, :second)})
      before = Counts.total({ctx.site.id, ctx.trigger.id, "all"})
      :ok = Held.due(ctx.site.id)
      assert [] = Enum.filter(held(ctx), &(&1.held_for == :guard))
      assert Counts.total({ctx.site.id, ctx.trigger.id, "all"}) == before + 1
    end

    test "a start that waits at a limit keeps no other start from its turn", ctx do
      ctx = limits!(ctx, %{"door_day" => "1"})
      send!(ctx, "a", "one thing")
      send!(ctx, "b", "two things")
      assert [_one] = held(ctx)

      {:ok, run} =
        MishkaAutomation.start_run(%{workflow_id: ctx.workflow.id, input: %{}}, opts(ctx))

      assert run.state == :queued
    end
  end

  describe "the door's money" do
    test "spent lets nothing run: its next message waits for the next day", ctx do
      ctx = limits!(ctx, %{"money_day" => "0.5"})
      assert send!(ctx, "a", "one thing").outcome == :started
      :ok = Limits.spent(ctx.site.id, ctx.trigger.id, Decimal.new("0.49"))
      assert send!(ctx, "b", "two things").outcome == :started
      :ok = Limits.spent(ctx.site.id, ctx.trigger.id, Decimal.new("0.02"))
      assert %{outcome: :queued, note: note} = send!(ctx, "c", "three things")
      assert note =~ "may spend on models today"
      assert [%{held_until: %DateTime{} = until}] = held(ctx)
      assert DateTime.compare(until, DateTime.utc_now()) == :gt
    end
  end

  test "a new account waits for a person, a known one and an old one do not", ctx do
    ctx = limits!(ctx, %{"new_account_days" => "7"})
    young = %{"hash" => "young", "since" => DateTime.to_iso8601(DateTime.utc_now())}
    old = %{"hash" => "old", "since" => "2020-01-01T00:00:00Z"}

    assert %{outcome: :queued} = send!(ctx, "x", "one thing", %{writer: young})
    assert [%{held_until: nil, held_writer: "young"}] = held(ctx)

    assert send!(ctx, "x", "one thing", %{writer: %{"hash" => "unsaid", "since" => nil}}).outcome ==
             :queued

    assert send!(ctx, "x", "one thing", %{writer: old}).outcome == :started
  end

  describe "a check of a plugin" do
    setup do
      plug_in(Events.guard_check(), Spam)
    end

    test "holds with its own sentence, and one that raises or answers anything else holds too",
         ctx do
      assert send!(ctx, "a", "a good word").outcome == :started
      assert send!(ctx, "a", "buy this now").note == "It looks like spam."
      assert send!(ctx, "a", "boom and gone").note =~ "could not run"
      assert send!(ctx, "a", "odd one here").note =~ "could not run"
      assert length(held(ctx)) == 3
    end

    test "says nothing of itself to a caller who waits for the answer", ctx do
      answering = %{ctx.trigger | settings: Map.put(ctx.trigger.settings, "respond", "output")}

      assert {:limited, said, _} =
               Limits.asked(answering, %{payload: %{"text" => "buy this now"}})

      refute said =~ "spam"
    end
  end

  describe "who is not asked" do
    test "a test, a run's own call and what was counted before", ctx do
      ctx = limits!(ctx, %{"door_day" => "1"})
      given = %{payload: %{"text" => "a b"}}
      assert :ok = Limits.asked(ctx.trigger, given)

      for more <- [%{sandbox: true}, %{counted: true}, %{origin: %{}}],
          do: assert(:ok = Limits.asked(ctx.trigger, Map.merge(given, more)))

      assert {:held, _} = Limits.asked(ctx.trigger, given)
    end

    test "a schedule", ctx do
      assert :ok =
               Limits.asked(%{ctx.trigger | type: "schedule", limits: %{"door_day" => 1}}, %{})

      assert Counts.total({ctx.site.id, ctx.trigger.id, "all"}) == 0
    end
  end

  test "the site's values hold where the trigger has none, and a signed webhook has room by itself",
       ctx do
    :ok = put_setting("automation.triggers.door_day", 5, ctx.site.id)
    assert Limits.of(ctx.trigger)["door_day"] == 0
    assert Limits.of(%{ctx.trigger | settings: %{"verify" => "address"}})["door_day"] == 5
    assert Limits.of(%{ctx.trigger | limits: %{"door_day" => 9}})["door_day"] == 9
  end

  defp put_setting(key, value, site_id) do
    {:ok, _} = MishkaCmsCore.Settings.put(key, value, site_id: site_id)
    :ok
  end

  test "the limits cost a run no query after the day's first", ctx do
    ctx = limits!(ctx, %{"writer_in" => "from"})

    asked = fn ->
      queries(fn ->
        Limits.asked(ctx.trigger, %{
          payload: %{"from" => "a", "text" => "#{System.unique_integer()} x"}
        })
      end)
    end

    asked.()
    assert {:ok, []} = asked.()
  end

  describe "let it begin" do
    setup ctx do
      ctx = limits!(ctx, %{"door_day" => "1"})
      send!(ctx, "a", "one thing")
      send!(ctx, "b", "two things")
      [run] = held(ctx)
      Map.put(ctx, :run, run)
    end

    test "a person who may run the workflow lets one begin", ctx do
      assert {:ok, _run} = Scope.update(ctx.run, :let_begin, ctx.admin)
      assert held(ctx) == []
      assert {:error, %Ash.Error.Invalid{}} = Scope.update(ctx.run, :let_begin, ctx.admin)
    end

    test "a viewer may not, and no agent may", ctx do
      viewer =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      MishkaAutomation.add_member!(
        %{project_id: ctx.project.id, user_id: viewer.id, role: :viewer},
        opts(ctx)
      )

      assert {:error, %Ash.Error.Forbidden{}} = Scope.update(ctx.run, :let_begin, viewer)

      assert {:error, %Ash.Error.Forbidden{}} =
               ctx.run
               |> Ash.Changeset.for_update(
                 :let_begin,
                 %{},
                 [context: %{shared: %{hub: %{}}}] ++ opts(ctx)
               )
               |> Ash.update()

      assert [_still] = held(ctx)
    end
  end

  test "a signal says why, and the trigger's change is a line of the log", ctx do
    ctx = limits!(ctx, %{"door_day" => "1"})
    send!(ctx, "a", "one thing")
    send!(ctx, "b", "two things")

    assert Signal
           |> Ash.read!(tenant: ctx.site.id, authorize?: false)
           |> Enum.any?(&(&1.note && &1.note =~ "this door"))

    assert [%{kind: :limits_changed, fields: ["door_day"]}] =
             Ash.read!(MishkaAutomation.TriggerChange, tenant: ctx.site.id, authorize?: false)

    assert {:error, %Ash.Error.Invalid{}} =
             Scope.update(ctx.trigger, :set_limits, %{limits: %{"door_day" => "-4"}}, ctx.admin)

    assert {:error, %Ash.Error.Invalid{}} =
             Scope.update(ctx.trigger, :set_limits, %{limits: %{"writer_in" => "a b"}}, ctx.admin)

    assert %Trigger{limits: %{"door_day" => 1}} =
             Ash.get!(Trigger, ctx.trigger.id, tenant: ctx.site.id, authorize?: false)
  end
end
