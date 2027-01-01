# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.AnswerTheCallerTest do
  @moduledoc """
  A workflow answers inside the action that asks (`MishkaAutomation.Triggers.Answer`, #146): a post with a
  banned word is not published and the form says why, a clean one is, and a shop goes on with the
  price a workflow says. A run that is late, raises, finds no place or says nothing leaves it to the
  trigger's fallback, a workflow that is off is not asked, and the action waits no longer than its
  trigger says, runs no query for the answer and keeps no late message. No run, signal or job is
  stored.
  """

  # The taps, the compiled events and the settings cache are every test's.
  use MishkaAutomation.Test.Case, async: false

  import ExUnit.CaptureLog, only: [with_log: 1]
  import MishkaAutomation.Test.Memory, only: [gate_heard: 0]

  alias MishkaAutomation.{Run, Signal}
  alias MishkaAutomation.Settings.Switch
  alias MishkaAutomation.Test.{AnswerDesk, BlogDesk, ProbeShop}
  alias MishkaAutomation.Triggers.{Answer, Taps, TurnedAway}
  alias MishkaCmsCore.Settings
  alias MishkaInstaller.Event.{Event, Hook}

  @before "blog:post:before_publish"
  @price "probe_shop:price:asked"
  @refusal "The check is not there right now. Try again soon."
  @refuse %{"fallback" => "refuse", "refusal" => @refusal}

  setup do
    BlogDesk.install!()
    AnswerDesk.open!()
    %{ref: watch_telemetry([Answer.answered_event()])}
  end

  defp desk(ctx, settings \\ %{}),
    do: @before |> AnswerDesk.draft(settings) |> AnswerDesk.site!() |> Map.merge(ctx)

  defp publish(ctx, title) do
    BlogDesk.BlogPost
    |> Ash.Changeset.for_create(
      :create,
      %{title: title, slug: Ash.UUID.generate(), content: "<p>Text</p>", status: :published},
      tenant: ctx.site.id,
      actor: ctx.admin,
      authorize?: false
    )
    |> Ash.create()
  end

  # A write no plugin was asked about yet.
  defp draft(site_id) do
    fields = %{title: "Blue mugs", slug: "blue-mugs", content: "<p>Text</p>"}
    Ash.Changeset.for_create(BlogDesk.BlogPost, :create, fields, tenant: site_id)
  end

  defp said({:error, %Ash.Error.Invalid{errors: errors}}),
    do: Enum.map(errors, &unmarked(&1.message))

  defp said({:ok, %{status: status}}), do: status

  defp outcome(%{ref: ref, site: %{id: site_id}}) do
    assert_received {_answered, ^ref, %{ms: ms}, %{site_id: ^site_id} = told}
    assert is_integer(ms)
    {told.outcome, told.fallback}
  end

  defp nothing_stored(ctx) do
    for resource <- [Run, Signal],
        do: assert(Ash.read!(resource, tenant: ctx.site.id, authorize?: false) == [])

    assert %{success: 0, failure: 0} = Oban.drain_queue(queue: :automation)
  end

  describe "a post" do
    test "with a banned word is refused with the workflow's sentence, a clean one goes live",
         ctx do
      ctx = desk(ctx)

      assert said(publish(ctx, "Win at the casino")) == [AnswerDesk.reason()]
      assert outcome(ctx) == {:refused, nil}
      assert BlogDesk.posts(ctx.site.id) == []

      assert said(publish(ctx, "Blue mugs")) == :published
      assert outcome(ctx) == {:passed, nil}
      nothing_stored(ctx)
    end

    test "is read as it would be saved, by a run one level deeper that knows where it comes from",
         ctx do
      ctx = desk(ctx)
      post = BlogDesk.post!(ctx.site.id, %{title: "Old title", status: :draft})

      assert {:ok, %{title: "New title"}} =
               post
               |> Ash.Changeset.for_update(:update, %{title: "New title", status: :published},
                 tenant: ctx.site.id,
                 authorize?: false
               )
               |> Ash.update()

      assert_received {:at_desk, _run, input, context}
      assert %{"title" => "New title", "status" => "published", "action" => "update"} = input
      assert input["id"] == post.id
      assert %{memory: true, origin: %{workflow_id: workflow_id, depth: 0}} = context
      assert workflow_id == ctx.workflow.id
    end

    test "a run writes is asked about too, and the answering run is one level deeper", ctx do
      ctx = desk(ctx)
      origin = %{workflow_id: Ash.UUID.generate(), run_id: Ash.UUID.generate(), depth: 1}

      changeset =
        draft(ctx.site.id)

      Hook.call(@before, changeset, meta: %{actor: nil, site_id: ctx.site.id, origin: origin})
      assert_received {:at_desk, _run, _input, %{origin: %{depth: 2}}}
    end
  end

  test "a shop goes on with the price a workflow says, and with its own when it says none", ctx do
    price =
      AnswerDesk.draft(
        @price,
        %{"only_when" => ~s(thing is "mug")},
        [AnswerDesk.step("say", "flow.answer", %{"values" => %{"price" => "7"}})],
        []
      )

    ctx = price |> AnswerDesk.site!() |> Map.merge(ctx)

    assert to_string(ProbeShop.price("mug", 10, ctx.site.id)) == "7"
    assert outcome(ctx) == {:changed, nil}

    assert ProbeShop.price("plate", 10, ctx.site.id) == 10
    assert outcome(ctx) == {:not_there, nil}

    TurnedAway.flush()

    assert [%{unmatched_today: 1}] =
             MishkaAutomation.list_triggers!(ctx.workflow.id,
               actor: ctx.admin,
               tenant: ctx.site.id,
               load: [:unmatched_today]
             )
  end

  describe "no answer" do
    test "in time: the post goes live, or is refused when the trigger says so", ctx do
      ctx = desk(ctx, %{"timeout_ms" => 50})

      {result, log} = with_log(fn -> publish(ctx, "It waits") end)
      assert said(result) == :published
      assert outcome(ctx) == {:timeout, "pass"}
      assert log =~ "did not answer #{@before}"

      # Its run ended with it, and what it still says never comes to the person's process.
      assert_received {:at_desk, run, _input, _context}
      down = Process.monitor(run)
      assert_receive {:DOWN, ^down, :process, ^run, _ended}
      {:messages, kept} = Process.info(self(), :messages)
      refute Enum.any?(kept, &match?({ref, _late} when is_reference(ref), &1))
    end

    test "refuses with the trigger's sentence when it says refuse", ctx do
      ctx = desk(ctx, Map.put(@refuse, "timeout_ms", 50))

      {result, _log} = with_log(fn -> publish(ctx, "It waits") end)
      assert said(result) == [@refusal]
      assert outcome(ctx) == {:timeout, "refuse"}
    end

    test "from a step that raises, or a run that finds no place", ctx do
      ctx = desk(ctx, @refuse)

      {raised, log} = with_log(fn -> publish(ctx, "It raises") end)
      assert said(raised) == [@refusal]
      assert log =~ "(failed), so its fallback did: refuse"
      assert outcome(ctx) == {:failed, "refuse"}

      waiting =
        for _n <- 1..Answer.at_once(), do: held()

      {full, log} = with_log(fn -> publish(ctx, "Blue mugs") end)
      assert said(full) == [@refusal]
      assert outcome(ctx) == {:full, "refuse"}
      assert log =~ "(full)"

      for pid <- waiting do
        down = Process.monitor(pid)
        send(pid, :stop)
        assert_receive {:DOWN, ^down, :process, ^pid, _ended}
      end

      assert said(publish(ctx, "Blue mugs")) == :published
    end

    # One place of the helpers' supervisor taken, as an action that waits takes it.
    defp held do
      [{Task.Supervisor, opts}] = Answer.children()

      {:ok, pid} =
        Task.Supervisor.start_child(opts[:name], fn ->
          receive do
            :stop -> :ok
          end
        end)

      pid
    end
  end

  test "a workflow that is not there is not asked, though its fallback refuses", ctx do
    ctx = desk(ctx, @refuse)
    site_id = ctx.site.id
    casino = fn -> said(publish(ctx, "Win at the casino")) end
    assert casino.() == [AnswerDesk.reason()]

    Settings.put(Switch.keys().on, false, site_id: site_id)
    assert casino.() == :published
    Settings.put(Switch.keys().on, true, site_id: site_id)

    for state <- [:paused, :durable] do
      {:ok, _row} = MishkaAutomation.control_site_memory(state, %{reason: "A test"}, opts(ctx))
      gate_heard()
      assert casino.() == :published
    end
  end

  test "a site that asks nobody pays nothing, and an asked one runs no query of its own", ctx do
    ctx = desk(ctx)
    other = create_site!()

    changeset =
      draft(other.id)

    meta = &%{actor: nil, site_id: &1, origin: nil}

    assert {^changeset, []} =
             queries(fn -> Hook.call(@before, changeset, meta: meta.(other.id)) end)

    refute_received {_answered, _ref, _ms, %{outcome: _outcome}}

    assert {%Ash.Changeset{valid?: true}, []} =
             queries(fn -> Hook.call(@before, changeset, meta: meta.(ctx.site.id)) end)

    assert outcome(ctx) == {:passed, nil}
  end

  test "the taps know who answers, and forget it with the workflow", ctx do
    ctx = desk(ctx)
    assert %{workflow_id: workflow_id} = Taps.answering(@before, ctx.site.id)
    assert workflow_id == ctx.workflow.id

    MishkaAutomation.pause_workflow!(ctx.workflow, opts(ctx))
    :sys.get_state(Taps)
    assert Taps.answering(@before, ctx.site.id) == nil
    assert said(publish(ctx, "Win at the casino")) == :published
  end

  test "a tap that another starting server removed is put back by itself, with nobody saving",
       ctx do
    ctx = desk(ctx)
    tap = Taps.tap_module(@before)
    taps = watch_telemetry(Taps.tap_events())

    {:ok, _} = Event.unregister(:name, tap, false)
    :sys.get_state(Taps)

    assert_received {[:mishka_cms, :automation_tap, :tapped], ^taps, _,
                     %{event: @before, outcome: :ok}}

    assert %{status: :started} = Event.get(:name, tap)
    assert said(publish(ctx, "Win at the casino")) == [AnswerDesk.reason()]
  end
end
