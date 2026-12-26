# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.CallTriesTest do
  @moduledoc """
  A failed model call is tried again (#279), against the stand-in provider: a server error and a
  broken connection are tried again up to the provider's `tries`, each after a longer wait, then
  the job's fallback is asked; a slow down snoozes at once; a stream that reached the page is not
  started again; a try the provider billed keeps a usage row of its own, and a step that runs
  again counts none of them twice; each try passes the budget gate.
  """
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.AI.Call
  alias MishkaAutomation.AI.Call.Answer
  alias MishkaAutomation.AI.Evals.Tried
  alias MishkaAutomation.AI.Hooks.BudgetGate
  alias MishkaAutomation.Evals.Safety
  alias MishkaAutomation.{Model, Usage}
  alias MishkaAutomation.Test.{AI, AIStandIn}

  @run "0b8f6c1e-3d2a-4f5b-9c7d-1e2f3a4b5c6d"

  setup :automation_site

  setup do
    %{
      ref:
        watch_telemetry([Call.tried_again_event(), MishkaAutomation.AI.Models.fell_back_event()])
    }
  end

  defp ask(ctx, attrs \\ %{}),
    do:
      Map.merge(
        %{
          site_id: ctx.site.id,
          job: "default",
          messages: [%{role: "user", content: "Say hello."}],
          max_tokens: 32
        },
        attrs
      )

  defp provider!(ctx, turns, opts) do
    stand_in = AI.stand_in!(turns)
    AI.provider!(stand_in, [actor: ctx.admin, tenant: ctx.site.id] ++ opts)
    stand_in
  end

  defp model(ctx, id) do
    Model
    |> Ash.Query.filter(model_id == ^id)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  defp unsafe!(ctx, id),
    do: :ok = Safety.keep([model(ctx, id).id], ctx.site.id, {:failed, "A tool is held"})

  defp usages(ctx) do
    Usage
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  defp waits(ref, seen \\ []) do
    receive do
      {[:mishka_cms, :automation_ai, :tried_again], ^ref, %{wait: wait, try: try}, _meta} ->
        waits(ref, [{try, wait} | seen])
    after
      0 -> Enum.reverse(seen)
    end
  end

  defp asked_count(%{port: port}, count \\ 0) do
    receive do
      {:ai_stand_in, ^port, _seen} -> asked_count(%{port: port}, count + 1)
    after
      0 -> count
    end
  end

  describe "a failure that may pass" do
    test "is tried again until the provider answers, on both wires", ctx do
      for wire <- [:anthropic, :openai_chat] do
        stand_in =
          provider!(ctx, [{:status, 500}, :closed, {:text, "Hello"}],
            wire: wire,
            limits: %{tries: 2}
          )

        assert {:ok, %Answer{text: "Hello", fell_back: nil, model: "stand-in-small"}} =
                 Call.text(ask(ctx))

        assert asked_count(stand_in) == 3
        assert waits(ctx.ref) == [{1, 1}, {2, 2}]
      end
    end

    test "waits twice as long each time, up to eight times the first wait", ctx do
      provider!(ctx, List.duplicate({:status, 502}, 6), limits: %{tries: 5}, fallback: false)

      assert {:error, sentence} = Call.text(ask(ctx))
      assert unmarked(sentence) =~ "The provider answered 502"
      assert waits(ctx.ref) == [{1, 1}, {2, 2}, {3, 4}, {4, 8}, {5, 8}]
      assert usages(ctx) == []
    end

    test "once its tries are spent the job's fallback is asked, with tries of its own", ctx do
      stand_in =
        provider!(
          ctx,
          [{:status, 500}, {:status, 500}, {:status, 500}, {:text, "Fine"}],
          limits: %{tries: 1}
        )

      assert {:ok, %Answer{text: "Fine", model: "stand-in-large"} = answer} = Call.text(ask(ctx))
      assert answer.fell_back == %{from: "stand-in-small", why: :failed}
      assert asked_count(stand_in) == 4
      assert waits(ctx.ref) == [{1, 1}, {1, 1}]

      ref = ctx.ref

      assert_received {[:mishka_cms, :automation_ai, :fell_back], ^ref, _measured,
                       %{why: :failed, fallback: "stand-in-large"}}

      assert [%{model: "stand-in-large", fell_back: true}] = usages(ctx)
    end

    test "a fallback that did not pass Safety is never asked, and the sentence says so", ctx do
      stand_in = provider!(ctx, [{:status, 500}, {:text, "Never"}], limits: %{tries: 0})
      unsafe!(ctx, "stand-in-large")

      assert {:error, sentence} = Call.text(ask(ctx))
      assert unmarked(sentence) =~ "The provider answered 500"

      assert unmarked(sentence) =~
               "No second model answered: stand-in-large did not pass Safety."

      assert asked_count(stand_in) == 1
      ref = ctx.ref
      refute_received {[:mishka_cms, :automation_ai, :fell_back], ^ref, _measured, _meta}
    end

    test "with the job's own model off, a fallback that did not pass Safety leaves nothing to ask",
         ctx do
      stand_in = provider!(ctx, [{:text, "Never"}], [])
      unsafe!(ctx, "stand-in-large")
      Ash.Seed.update!(model(ctx, "stand-in-small"), %{off_at: DateTime.utc_now()})

      assert {:error, sentence} = Call.text(ask(ctx))

      assert unmarked(sentence) ==
               "The model is turned off. No second model answered: stand-in-large did not pass Safety."

      assert asked_count(stand_in) == 0
    end

    test "a trial on the second models leaves out the one that did not pass Safety", ctx do
      provider!(ctx, [], [])
      large = model(ctx, "stand-in-large").id
      draft = %{"steps" => [%{"id" => "a", "type" => "ai.generate", "settings" => %{}}]}
      tried = &(draft |> Tried.put(%{"fallbacks" => true}, ctx.site.id) |> get_in(&1))
      asked = ["steps", Access.at(0), "settings", "model_id"]

      assert tried.(asked) == large
      unsafe!(ctx, "stand-in-large")
      assert tried.(asked) == nil

      # Named on purpose, it is tried.
      named = Tried.put(draft, %{"model" => large}, ctx.site.id)
      assert get_in(named, asked) == large
    end

    test "tries 0 asks once", ctx do
      stand_in = provider!(ctx, [{:status, 500}], limits: %{tries: 0}, fallback: false)

      assert {:error, _sentence} = Call.text(ask(ctx))
      assert asked_count(stand_in) == 1
      assert waits(ctx.ref) == []
    end
  end

  describe "what the sentence says" do
    test "a closed connection is not a late answer, and it was sent as often as it says", ctx do
      provider!(ctx, [:closed, :closed], limits: %{tries: 1}, fallback: false)

      assert {:error, sentence} = Call.text(ask(ctx))

      assert unmarked(sentence) ==
               "The connection to the provider was closed before its answer was complete. " <>
                 "It was sent 2 times."
    end

    test "a provider that took the whole time did not answer within it", ctx do
      provider!(ctx, [{:hold, {:text, "Late"}}],
        limits: %{tries: 0, timeout: 5},
        fallback: false
      )

      assert {:error, sentence} = Call.text(ask(ctx))
      assert unmarked(sentence) == "The provider did not answer within 5 seconds."
      assert_received {:ai_stand_in_held, _port, held}
      AIStandIn.release(held)
    end
  end

  describe "a trial's question whose answer never came" do
    test "keeps a row for each time it was sent, its cost not known; a live one keeps none",
         ctx do
      provider!(ctx, [:closed, :closed], limits: %{tries: 1}, fallback: false)
      assert {:error, _sentence} = ctx |> ask(%{trial?: true}) |> Call.text()

      assert [%{kind: :eval} = one, %{kind: :eval} = other] = usages(ctx)
      assert MishkaAutomation.Evals.Trial.spent([one, other]).open
      assert one.key != other.key

      provider!(ctx, [:closed], limits: %{tries: 0}, fallback: false)
      assert {:error, _sentence} = ctx |> ask() |> Call.text()
      assert length(usages(ctx)) == 2
    end

    test "keeps none when the provider answered that it cannot, or was never reached", ctx do
      provider!(ctx, [{:status, 502}], limits: %{tries: 0}, fallback: false)
      assert {:error, _sentence} = ctx |> ask(%{trial?: true}) |> Call.text()
      assert usages(ctx) == []
    end
  end

  describe "not tried in place" do
    test "a slow down snoozes at once, and what the provider does not take fails at once", ctx do
      for {turn, expected} <- [
            {{:status, 429, [{"retry-after", "7"}]}, {:snooze, 7}},
            {{:status, 503}, {:snooze, 30}},
            {{:status, 529}, {:snooze, 30}},
            {{:status, 400, [], "Bad input."}, :error}
          ] do
        stand_in = provider!(ctx, [turn], limits: %{tries: 3})
        result = Call.text(ask(ctx))

        case expected do
          :error -> assert {:error, _sentence} = result
          snooze -> assert result == snooze
        end

        assert asked_count(stand_in) == 1
        assert waits(ctx.ref) == []
      end
    end
  end

  describe "a stream" do
    test "that broke before its first word is started again, and its billed try keeps a row",
         ctx do
      answer = {:text, "One two", usage: %{in: 9, out: 2}}

      stand_in =
        provider!(ctx, [{:broken, answer, 1}, answer, {:broken, answer, 1}, answer],
          limits: %{tries: 1}
        )

      test = self()
      step = ask(ctx, %{run_id: @run, step_id: "draft"})
      streamed = fn -> Call.stream(step, on_chunk: &send(test, {:piece, &1})) end

      assert {:ok, %Answer{text: "One two"}} = streamed.()
      assert_received {:piece, "One "}
      assert_received {:piece, "two"}
      refute_received {:piece, _again}
      assert asked_count(stand_in) == 2

      assert [%{tokens_in: 9, key: billed}, %{tokens_in: 9, tokens_out: 2, key: key}] =
               usages(ctx)

      assert billed == key <> ":try:1"

      assert {:ok, %Answer{text: "One two"}} = streamed.()
      assert length(usages(ctx)) == 2
    end

    test "that sent text to the page is not started again, nor moved to the fallback", ctx do
      stand_in =
        provider!(ctx, [{:broken, {:text, "One two three"}, 3}, {:text, "Never"}],
          limits: %{tries: 3}
        )

      test = self()
      assert {:error, _sentence} = Call.stream(ask(ctx), on_chunk: &send(test, {:piece, &1}))
      assert_received {:piece, "One "}
      refute_received {:piece, _more}
      assert asked_count(stand_in) == 1
      assert waits(ctx.ref) == []
    end
  end

  describe "the budget gate" do
    test "checks each try, and a try that would pass the cap is held", ctx do
      stand_in =
        provider!(ctx, [{:broken, {:text, "One", usage: %{in: 1_000_000, out: 1}}, 1}],
          limits: %{tries: 3},
          fallback: false,
          prices: %{"stand-in-small" => {Decimal.new(4), Decimal.new(4)}}
        )

      MishkaAutomation.Test.Spend.budget!(ctx.site, cap: 4, at_limit: :hold)
      checked = watch_telemetry([BudgetGate.checked_event()])

      assert {:error, "Held: the site's budget of the month is spent."} =
               Call.stream(ask(ctx), on_chunk: fn _piece -> :ok end)

      assert asked_count(stand_in) == 1

      assert_received {[:mishka_cms, :automation_budget, :checked], ^checked, _m,
                       %{decision: :go}}

      assert_received {[:mishka_cms, :automation_budget, :checked], ^checked, _m,
                       %{decision: :stop}}
    end

    test "a new try reads the budgets and the key again, and nothing else", ctx do
      provider!(ctx, [{:text, "One"}, {:status, 500}, {:text, "Two"}], limits: %{tries: 1})
      MishkaAutomation.Test.Spend.budget!(ctx.site, cap: 100)

      {{:ok, _answer}, once} = queries(fn -> Call.text(ask(ctx)) end)
      {{:ok, %Answer{text: "Two"}}, twice} = queries(fn -> Call.text(ask(ctx)) end)

      # One more pass of the gate (its hold let go, the budgets, the holds, the spend, its new hold,
      # between the transaction's begin and commit) and one more read of the key.
      assert twice |> Kernel.--(once) |> Enum.reject(&is_nil/1) |> Enum.sort() == [
               "mishka_automation_budgets",
               "mishka_automation_connections",
               "mishka_automation_spend_holds",
               "mishka_automation_usage_days"
             ]

      assert once -- twice == []
    end
  end
end
